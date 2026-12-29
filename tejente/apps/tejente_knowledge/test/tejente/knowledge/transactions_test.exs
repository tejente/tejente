defmodule Tejente.Knowledge.TransactionsTest do
  # Guards for ADR-009: notices are written with their effects, and no external call
  # (embeddings, vault, notifier) runs while area locks are held.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Subscriptions.Application.DeliverNotices
  alias Tejente.Knowledge.Test.FlakyGraph
  alias Tejente.Knowledge.Test.InMemory.{HashingEmbedder, Notifier, UnitOfWork, Vault}

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."

  # Every external port records a violation if it is called inside a transaction.
  # The transaction depth and the violations live in the test process.
  defmodule Guard do
    @moduledoc false
    def start, do: Process.put({__MODULE__, :state}, {0, []})
    def violations, do: Process.get({__MODULE__, :state}) |> elem(1) |> Enum.reverse()

    def inside(fun) do
      bump(1)

      try do
        fun.()
      after
        bump(-1)
      end
    end

    def check(name) do
      {open, v} = Process.get({__MODULE__, :state})
      if open > 0, do: Process.put({__MODULE__, :state}, {open, [name | v]})
    end

    defp bump(by) do
      {open, v} = Process.get({__MODULE__, :state})
      Process.put({__MODULE__, :state}, {open + by, v})
    end
  end

  defmodule GuardedUow do
    @moduledoc false
    def in_area(scope, area, work), do: in_areas(scope, [area], work)

    def in_areas(scope, areas, work),
      do: UnitOfWork.in_areas(scope, areas, fn tx -> Guard.inside(fn -> work.(tx) end) end)
  end

  defmodule GuardedEmbedder do
    @moduledoc false
    defdelegate model(scope), to: HashingEmbedder

    def embed(scope, texts, input) do
      Guard.check("embedder.embed")
      HashingEmbedder.embed(scope, texts, input)
    end
  end

  defmodule GuardedVault do
    @moduledoc false
    defdelegate get(scope, ref), to: Vault
    defdelegate shred(scope, ref), to: Vault
    defdelegate list_expired(scope, now), to: Vault
    # asked under the vault lock (CU34): a query to the database on S3, a local file on disk
    defdelegate exists?(scope, ref), to: Vault

    def put(scope, content, meta) do
      Guard.check("vault.put")
      Vault.put(scope, content, meta)
    end
  end

  defmodule GuardedNotifier do
    @moduledoc false
    def deliver(scope, recipient, notice) do
      Guard.check("notifier.deliver")
      Notifier.deliver(scope, recipient, notice)
    end
  end

  defp forbid_external_calls_in_transactions(w) do
    Guard.start()

    %{
      w
      | d: %{
          w.d
          | uow: GuardedUow,
            embedder: GuardedEmbedder,
            vault: GuardedVault,
            notifier: GuardedNotifier
        }
    }
  end

  defp pending(w), do: Enum.reject(db(w).outbox, & &1.delivered)

  describe "transactions (ADR-009)" do
    test "TX1 no use case calls embeddings, vault or notifier while holding locks" do
      w = forbid_external_calls_in_transactions(setup())
      d = w.d

      norm = active_claim(w, area: "regulations", text: @zone_b)
      wool = active_claim(w, area: "building-solutions", text: @wool)

      {:ok, _} =
        Link.run(d, "ana", %{request_id: req(), from: wool, to: norm, type: :depends_on})

      active_claim(w,
        area: "regulations",
        type: :change,
        about: norm,
        text: "Zone B transmittance is 0.35."
      )

      {:ok, _} =
        Propose.run(
          d,
          "marta",
          cmd(
            area: "projects",
            text: "Benimaclet facade uses 10 cm wool.",
            source: %{
              location: "drive://x.pdf",
              file: %{content: <<1, 2>>, name: "x.pdf", media_type: "application/pdf"}
            }
          )
        )

      {:ok, dsp} =
        Dispute.run(d, "pedro", %{
          request_id: req(),
          id: wool,
          type: :doubtful,
          reason: "6 cm on site."
        })

      {:ok, _} =
        Decide.run(d, "ana", %{request_id: req(), ids: [dsp.dispute_id], action: :approve})

      {:ok, _} =
        ReportGap.run(d, "pedro", %{request_id: req(), question: "Which supplier in Castellón?"})

      # a simulated approval embeds before it locks too (DE10)
      {:ok, %{claim_id: proposal}} =
        Propose.run(d, "pedro", cmd(area: "building-solutions", text: "Sills are sloped."))

      {:ok, %{results: [%{ok: true}]}} =
        Decide.run(d, "ana", %{
          request_id: req(),
          ids: [proposal],
          action: :approve,
          dry_run: true
        })

      {:ok, _} = DeliverNotices.run(d)

      assert Guard.violations() == []
    end

    test "TX2 notices are enqueued with their effects and delivered later, one digest per recipient" do
      w = setup()
      {:ok, _} = Propose.run(w.d, "pedro", cmd(area: "building-solutions", text: @wool))

      {:ok, _} =
        Propose.run(
          w.d,
          "pedro",
          cmd(area: "building-solutions", text: "Roof waterproofing uses EPDM.")
        )

      # nothing sent by the use case itself
      assert Notifier.deliveries(w.env) == []
      assert length(pending(w)) == 2

      assert DeliverNotices.run(w.d) == {:ok, %{delivered: 2, failed: 0}}
      assert [delivery] = Notifier.deliveries(w.env)
      assert length(delivery.notice.items) == 2
      assert DeliverNotices.run(w.d) == {:ok, %{delivered: 0, failed: 0}}
    end

    test "TX3 a failed delivery stays pending and is retried" do
      w = setup()
      {:ok, _} = Propose.run(w.d, "pedro", cmd(area: "building-solutions", text: @wool))
      Notifier.fail(w.env, true)

      assert DeliverNotices.run(w.d) == {:ok, %{delivered: 0, failed: 1}}

      Notifier.fail(w.env, false)
      assert DeliverNotices.run(w.d) == {:ok, %{delivered: 1, failed: 0}}
    end

    test "TX2 a rolled-back write leaves no notice behind" do
      w = setup()
      norm = active_claim(w, area: "regulations", text: @zone_b)
      wool = active_claim(w, area: "building-solutions", text: @wool)

      {:ok, _} =
        Link.run(w.d, "ana", %{request_id: req(), from: wool, to: norm, type: :depends_on})

      before = length(db(w).outbox)
      # fails after the cascade enqueued notices
      FlakyGraph.arm(2)

      {:ok, _} =
        Decide.run(%{w.d | graph: FlakyGraph}, "luis", %{
          request_id: req(),
          ids: [norm],
          action: :archive,
          reason: "Repealed"
        })

      assert length(db(w).outbox) == before
    end
  end
end
