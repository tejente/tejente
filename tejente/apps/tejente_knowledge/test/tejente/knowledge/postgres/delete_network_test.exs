defmodule Tejente.Knowledge.Postgres.DeleteNetworkTest do
  @moduledoc """
  B3, ADR-031 (TN10): deleting a network removes every row and vault file of it
  and only of it. The `networks` context announces it with `NetworkDeleted`;
  Knowledge purges when the subscriber receives it.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Tejente.Knowledge.Test.Contracts.Helpers, only: [claim: 2, req: 0]

  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Follows.Domain.Follow
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Application.PurgeNetwork
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{NetworkStatusSubscriber, Repo, TenantGuard}
  alias Tejente.Knowledge.Subscriptions.Application.Subscribe
  alias Tejente.Knowledge.Test.Contracts.Scenario
  alias Tejente.Knowledge.Test.InMemory.{Env, Vault}
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.NetworksContracts.NetworkDeleted

  @moduletag :postgres

  @file_meta %{
    name: "a.txt",
    media_type: "text/plain",
    area: "building",
    visibility: "internal",
    retain_until: nil
  }

  setup_all do: Postgres.real_connections()

  setup do
    s = Scenario.new(Postgres.empty_stores())
    Env.add_network(s.env, "globex", %{areas: [], actors: []})
    globex = %{s.d | scope: Scope.new("globex", s.env)}
    populate(s)
    populate_globex(globex)
    %{s: s, globex: globex}
  end

  defp populate(s) do
    norm = Scenario.publish(s, "regulations", Scenario.norm())
    wool = Scenario.publish(s, "building", Scenario.wool())
    {:ok, _} = Link.run(s.d, "ana", %{request_id: req(), from: wool, to: norm, type: :depends_on})
    {:ok, _} = Search.run(s.d, "pedro", %{question: Scenario.wool()})
    {:ok, _} = Subscribe.run(s.d, "pedro", %{request_id: req(), target: %{claim: norm}})

    {:ok, _} =
      ReportGap.run(s.d, "pedro", %{
        request_id: req(),
        question: "Which supplier?",
        suggested_area: "building"
      })

    {:ok, _} =
      Dispute.run(s.d, "marta", %{request_id: req(), id: wool, type: :doubtful, reason: "?"})

    {:ok, _} = s.d.vault.put(s.d.scope, "a file of acme", @file_meta)
    follow(s.d)
  end

  # a workflow subscription and one mail waiting (ADR-125)
  defp follow(d) do
    d.uow.in_area(d.scope, "sales", fn tx ->
      :ok =
        d.follows.save(tx, %Follow{
          id: "wfsub_1",
          recipient: "pedro",
          workflow_id: "workflow_1",
          area: "sales",
          created_at: ~U[2026-12-10 10:00:00Z]
        })

      :ok =
        d.follows.enqueue(tx, %{
          follow_id: "wfsub_1",
          recipient: "pedro",
          event_id: "event_1",
          queued_at: ~U[2026-12-10 10:00:00Z],
          data: %{name: "case.started"}
        })

      :ok = d.follows.record_mail(tx, "pedro", ~U[2026-12-26 10:00:00Z], false)
    end)
  end

  defp populate_globex(d) do
    d.uow.in_area(d.scope, "sales", fn tx ->
      :ok = d.claims.save(tx, claim("g1", area: "sales"))
      :ok = d.graph.add(tx, %{from: "g1", to: "g0", type: :depends_on})

      :ok =
        d.vectors.upsert(tx, "g1", List.duplicate(0.1, 64), %{
          area: "sales",
          kind: :claim,
          model: "m"
        })
    end)

    {:ok, _} = d.vault.put(d.scope, "a file of globex", @file_meta)
    follow(d)
  end

  defp rows(network) do
    for table <- TenantGuard.tables(), table != "network_status", into: %{} do
      %{rows: [[count]]} =
        Repo.query!("SELECT count(*) FROM knowledge.#{table} WHERE network_id = $1", [network])

      {table, count}
    end
  end

  test "TN10 deleting a network leaves no row and no vault file of it", %{s: s} do
    assert rows("acme") |> Map.values() |> Enum.sum() > 20

    assert %{"workflow_follows" => 1, "workflow_mail" => 1, "workflow_mail_log" => 1} =
             rows("acme")

    assert map_size(Vault.files(s.d.scope)) == 1

    :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: "acme"}, s.d)

    assert rows("acme") |> Enum.reject(fn {_table, count} -> count == 0 end) == []
    assert Vault.files(s.d.scope) == %{}
    assert s.d.network_status.status(s.d.scope) == :deleted
  end

  test "TN10 a purge with no vault says so, naming only the network", %{s: s} do
    log =
      capture_log(fn ->
        :ok =
          NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: "acme"}, %{s.d | vault: nil})
      end)

    assert log =~ "[warning]"

    assert log =~
             "network acme was deleted with no vault configured: its files were not removed"

    assert rows("acme") |> Map.values() |> Enum.sum() == 0
  end

  test "TN10 purging again is harmless", %{s: s} do
    :ok = PurgeNetwork.run(s.d)
    :ok = PurgeNetwork.run(s.d)
    assert rows("acme") |> Map.values() |> Enum.sum() == 0
  end

  test "TN10 the other networks keep their rows and files", %{s: s, globex: globex} do
    before = rows("globex")
    assert Enum.sum(Map.values(before)) > 0

    :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: "acme"}, s.d)

    assert rows("globex") == before
    assert map_size(Vault.files(globex.scope)) == 1
    refute globex.network_status.status(globex.scope) == :deleted
  end
end
