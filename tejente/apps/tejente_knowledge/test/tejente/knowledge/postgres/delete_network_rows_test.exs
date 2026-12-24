defmodule Tejente.Knowledge.Postgres.DeleteNetworkRowsTest do
  # TN13: a write under way when its network is deleted leaves no row of it. The delete is the real one (the
  # subscriber and its purge) on real connections, run just before the transaction of the write or while it
  # is open.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.History.Infrastructure.AreasChangedSubscriber
  alias Tejente.Knowledge.Infrastructure.EventSubscriptions
  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Shared.Domain.{AiBudget, DomainError}

  alias Tejente.Knowledge.Shared.Infrastructure.{
    EctoAiUsageLog,
    EctoUnitOfWork,
    NetworkStatusSubscriber,
    Repo,
    TenantGuard
  }

  alias Tejente.Knowledge.Subscriptions.Infrastructure.MemberRemovedSubscriber
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.NetworksContracts.{AreasChanged, MemberRemoved, NetworkDeleted, NetworkResumed}

  @moduletag :postgres

  @text "The roof was checked"

  defmodule CrossedUnitOfWork do
    # the real one; what the test left runs once, before the transaction or inside it once the work is done
    alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork

    def in_area(scope, area, work), do: in_areas(scope, [area], work)

    def in_areas(scope, areas, work) do
      run(:before)

      EctoUnitOfWork.in_areas(scope, areas, fn tx ->
        result = work.(tx)
        run(:open)
        result
      end)
    end

    defp run(moment) do
      with {^moment, fun} <- Process.get(__MODULE__) do
        Process.delete(__MODULE__)
        fun.()
      end
    end
  end

  defmodule CrossedIdempotency do
    # the real one; what the test left runs just before the result is saved
    alias Tejente.Knowledge.Shared.Infrastructure.EctoIdempotencyStore, as: Store

    defdelegate get(scope, key), to: Store

    def save(reader, key, result) do
      if fun = Process.delete(__MODULE__), do: fun.()
      Store.save(reader, key, result)
    end
  end

  setup_all do: Postgres.real_connections()

  setup do
    %{d: Postgres.world().d}
  end

  defp delete(d),
    do: :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: "acme"}, d)

  defp rows(network \\ "acme") do
    for table <- TenantGuard.tables() -- ["network_status", "vault_deletions"],
        %{rows: [[count]]} =
          Repo.query!("SELECT count(*) FROM knowledge.#{table} WHERE network_id = $1", [network]),
        count > 0,
        do: {table, count}
  end

  defp propose(d, area \\ "projects") do
    Propose.run(d, "marta", %{
      request_id: req(),
      type: :new,
      area: area,
      text: @text,
      source: %{location: "drive://report.txt"}
    })
  end

  defp ingest(d) do
    fingerprint = "sha256:" <> Base.encode16(:crypto.hash(:sha256, @text), case: :lower)

    Ingest.run(d, "pedro", %{
      request_id: req(),
      area: "projects",
      mode: :pre_extracted,
      source: %{location: "drive://report.txt"},
      claims: [%{text: @text, excerpt: @text, excerpt_fingerprint: fingerprint}]
    })
  end

  defp crossed(d, moment, fun) do
    Process.put(CrossedUnitOfWork, {moment, fun})
    %{d | uow: CrossedUnitOfWork}
  end

  for {name, write} <- [propose: :propose, ingest: :ingest] do
    test "TN13 #{name} leaves no row when the delete ends before its transaction", %{d: d} do
      d = crossed(d, :before, fn -> delete(d) end)

      assert {:error, %DomainError{code: :not_found}} = write(unquote(write), d)
      assert rows() == []
    end

    test "TN13 the delete waits for the open transaction of #{name} and removes what it wrote", %{
      d: d
    } do
      me = self()

      crossed =
        crossed(d, :open, fn ->
          spawn_link(fn ->
            delete(d)
            send(me, :deleted)
          end)

          refute_receive :deleted, 500
        end)

      assert {:ok, _} = write(unquote(write), crossed)
      assert_receive :deleted, 5_000
      assert rows() == []
    end
  end

  defp write(:propose, d), do: propose(d)
  defp write(:ingest, d), do: ingest(d)

  test "TN13 a result saved outside a unit of work is refused after the delete", %{d: d} do
    Process.put(CrossedIdempotency, fn -> delete(d) end)

    assert {:error, %DomainError{code: :not_found}} =
             propose(%{d | idempotency: CrossedIdempotency}, "nowhere")

    assert rows() == []
  end

  test "TN13 no single statement writes a row of a deleted network", %{d: d} do
    delete(d)
    s = d.scope

    refused = [
      fn -> d.usage.record(s, %{at: DateTime.utc_now(), areas: [], result_ids: []}) end,
      fn -> d.questions.save(s, "c1", 1, ["why?"]) end,
      fn -> d.verdicts.save(s, "h1", "c1", 1, "m", %{score: 0.5, confidence: 0.5}) end,
      fn -> EventSubscriptions.put(subscription(), "server-a", 60_000) end,
      fn ->
        EctoAiUsageLog.save_budget(%AiBudget{
          network_id: "acme",
          monthly_limit: 5.0,
          alert_at: 0.8,
          updated_at: DateTime.utc_now(),
          updated_by: "admin"
        })
      end
    ]

    for write <- refused, do: assert_raise(DomainError, ~r/acme not found/, write)

    assert EventSubscriptions.renew("acme", "server-a", 60_000) == []
    assert EventSubscriptions.claim("acme", ["s1"], "server-a", 60_000) == []
    assert EventSubscriptions.adopt("acme", "s1", "server-a", 60_000) == :error
    assert rows() == []
  end

  defp subscription do
    %{
      network_id: "acme",
      id: "s1",
      name: "events",
      arguments: %{},
      url: "https://example.com/hook",
      secret: "whsec",
      principal: "p",
      member_id: "marta",
      cursor: nil,
      refresh_before: nil
    }
  end

  test "TN13 what a consumer had to write for a deleted network is done", %{d: d} do
    delete(d)

    assert :ok =
             MemberRemovedSubscriber.handle(
               %MemberRemoved{network_id: "acme", actor_id: "marta"},
               d
             )

    assert :ok =
             AreasChangedSubscriber.handle(
               %AreasChanged{
                 network_id: "acme",
                 area_id: "projects",
                 change: "retired",
                 actor_id: "ana"
               },
               d
             )

    assert rows() == []
  end

  test "TN13 two writers of different areas do not wait for each other", %{d: d} do
    EctoUnitOfWork.in_area(d.scope, "projects", fn _tx ->
      other =
        Task.async(fn -> EctoUnitOfWork.in_area(d.scope, "regulations", fn _tx -> :done end) end)

      assert Task.await(other, 2_000) == :done
    end)
  end

  test "TN13 a status recorded late does not bring a deleted network back", %{d: d} do
    delete(d)
    # what a resume that read the status before the delete writes after it
    :ok = d.network_status.record(d.scope, :active)
    assert d.network_status.status(d.scope) == :deleted

    :ok = NetworkStatusSubscriber.handle(%NetworkResumed{network_id: "acme"}, d)
    assert {:error, %DomainError{code: :not_found}} = propose(d)
  end

  test "TN13 a purge finds the rows of a network, whatever its status", %{d: d} do
    refute d.network_data.any?(d.scope)
    {:ok, _} = propose(d)
    assert d.network_data.any?(d.scope)
    delete(d)
    refute d.network_data.any?(d.scope)
  end
end
