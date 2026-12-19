defmodule Tejente.Knowledge.Postgres.ActivityTest do
  # AC2..AC6 on the real tables: the reads of the three logs and the use case over them.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, only: [cmd: 1, req: 0]

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Documents.Application.Deposit
  alias Tejente.Knowledge.History.Application.ListActivity
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    %{w: Postgres.world()}
  end

  defp agent(w, actor, name) do
    caller = %{actor: actor, api_key_id: "key_#{name}", api_key_name: name}
    %{w | d: %{w.d | scope: %{w.d.scope | caller: caller}}}
  end

  defp tick(w), do: Clock.set(w.env, DateTime.add(Clock.now(w.d.scope), 60))

  test "AC2 recent reads the newest events first, by type and from a date, with their position",
       %{w: w} do
    a = agent(w, "pedro", "Claude laptop")
    {:ok, _} = Propose.run(a.d, "pedro", cmd(area: "projects", text: "The site opens at 8:00."))
    tick(w)
    {:ok, _} = Propose.run(a.d, "pedro", cmd(area: "building-solutions", text: "Wool is 8 cm."))
    tick(w)
    {:ok, _} = Propose.run(a.d, "pedro", cmd(area: "projects", text: "The site closes at six."))

    all = w.d.events.recent(w.d.scope, %{}, 10)

    assert Enum.map(all, & &1.event.type) == [
             "ClaimPublished",
             "ProposalCreated",
             "ClaimPublished"
           ]

    assert Enum.map(all, & &1.seq) == Enum.sort(Enum.map(all, & &1.seq), :desc)

    assert [%{event: %{type: "ClaimPublished"}}] =
             w.d.events.recent(w.d.scope, %{types: ["ClaimPublished"]}, 1)

    from = DateTime.add(Clock.now(w.d.scope), -90)
    assert length(w.d.events.recent(w.d.scope, %{from: from}, 10)) == 2
  end

  test "AC2 activity reads the questions newest first, without the vector or the candidates", %{
    w: w
  } do
    a = agent(w, "pedro", "Claude laptop")
    {:ok, _} = Propose.run(a.d, "pedro", cmd(area: "projects", text: "The site opens at 8:00."))

    {:ok, _} =
      Search.run(a.d, "pedro", %{question: "The site opens at 8:00.", areas: ["projects"]})

    tick(w)

    {:ok, _} =
      Search.run(a.d, "pedro", %{question: "Nobody wrote this down?", areas: ["projects"]})

    [newest, oldest] = w.d.usage.activity(w.d.scope, %{from: ~U[2026-01-01 00:00:00Z], limit: 10})

    assert newest.entry.question == "Nobody wrote this down?"
    assert oldest.entry.question == "The site opens at 8:00."
    assert newest.seq > oldest.seq
    refute Map.has_key?(newest.entry, :vector)
    refute Map.has_key?(newest.entry, :candidates)
    assert newest.entry.via == "Claude laptop" and newest.entry.via_id == "key_Claude laptop"
    assert [_] = w.d.usage.activity(w.d.scope, %{from: ~U[2026-01-01 00:00:00Z], limit: 1})
  end

  test "AC6 total sums a window, of one member when asked, and cost_of splits by document and job",
       %{w: w} do
    scope = w.d.scope
    at = Clock.now(scope)

    entry = fn cost, extra ->
      Map.merge(
        %{
          at: at,
          actor_id: "pedro",
          kind: "chat",
          operation: "ask",
          model: "m",
          cost: Decimal.new(cost),
          cost_source: "provider",
          status: "ok"
        },
        extra
      )
    end

    :ok = EctoAiUsageLog.record(scope, entry.("0.010", %{document_id: "document_1"}))

    :ok =
      EctoAiUsageLog.record(
        scope,
        entry.("0.020", %{document_id: "document_1", actor_id: "marta"})
      )

    :ok = EctoAiUsageLog.record(scope, entry.("0.300", %{job_id: "job_1"}))
    :ok = EctoAiUsageLog.record(scope, entry.("9.000", %{at: DateTime.add(at, -40 * 86_400)}))

    window = %{from: DateTime.add(at, -86_400), to: DateTime.add(at, 60)}
    assert Decimal.equal?(w.d.ai_usage.total(scope, window), "0.33")
    assert Decimal.equal?(w.d.ai_usage.total(scope, Map.put(window, :actor_id, "pedro")), "0.31")

    assert %{"document_1" => doc} =
             w.d.ai_usage.cost_of(scope, :document_id, ["document_1", "document_2"])

    assert Decimal.equal?(doc, "0.03")
    assert %{"job_1" => job} = w.d.ai_usage.cost_of(scope, :job_id, ["job_1"])
    assert Decimal.equal?(job, "0.3")
    assert w.d.ai_usage.cost_of(scope, :job_id, []) == %{}
  end

  test "AC2 the list over the real tables: agents, people, other people's questions and costs", %{
    w: w
  } do
    pedro = agent(w, "pedro", "Claude laptop")
    marta = agent(w, "marta", "Informe semanal")

    {:ok, _} =
      Propose.run(pedro.d, "pedro", cmd(area: "projects", text: "The site opens at 8:00."))

    tick(w)

    {:ok, _} =
      Search.run(marta.d, "marta", %{question: "A question of Marta?", areas: ["projects"]})

    tick(w)

    {:ok, %{document_id: doc}} =
      Deposit.run(
        pedro.d,
        "pedro",
        %{
          request_id: req(),
          area: "projects",
          title: "Plan",
          text: "# Plan #{System.unique_integer([:positive])}"
        },
        %{
          key: "muse"
        }
      )

    :ok =
      EctoAiUsageLog.record(w.d.scope, %{
        at: Clock.now(w.d.scope),
        actor_id: "pedro",
        kind: "chat",
        operation: "x",
        model: "m",
        cost: Decimal.new("0.5"),
        cost_source: "provider",
        status: "ok",
        document_id: doc
      })

    assert {:ok, r} = ListActivity.run(w.d, "pedro", %{scope: :network}, %{network_costs: true})

    assert Enum.map(r.items, & &1.verb) == [:deposited, :asked, :published]
    assert [%{object: nil, via: "Informe semanal"}] = Enum.filter(r.items, &(&1.kind == :ask))
    assert [%{cost: cost}] = Enum.filter(r.items, &(&1.kind == :doc))
    assert Decimal.equal?(cost, "0.5")
    assert Decimal.equal?(r.tiles.cost, "0.5")
    assert r.agents == ["Claude laptop", "Informe semanal"]

    # the words of another person's question are not searched; her name, which is shown, is
    assert {:ok, %{total: 0}} =
             ListActivity.run(w.d, "pedro", %{scope: :network, keywords: ["question"]})

    assert {:ok, %{total: 1}} =
             ListActivity.run(w.d, "pedro", %{scope: :network, keywords: ["marta"]})
  end
end
