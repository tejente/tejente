defmodule Tejente.Networks.Postgres.AdminLogTest do
  @moduledoc "SPRINT-042: the Ecto adapter of the admin log and the subscriber of what `accounts` publishes."
  use Tejente.Networks.Test.DataCase, async: true

  alias Tejente.AccountsContracts.NetworkAdminActed
  alias Tejente.Networks.AdminLog.Domain.Entry
  alias Tejente.Networks.AdminLog.Infrastructure.AccountsSubscriber
  alias Tejente.Networks.AdminLog.Infrastructure.Persistence.EctoAdminLog

  @moduletag :postgres

  @at ~U[2026-12-19 10:00:00Z]

  defp record(network, event, by, on, seconds) do
    :ok =
      EctoAdminLog.record(
        Entry.new(network, %{
          event: event,
          by: by,
          on: on,
          at: DateTime.add(@at, seconds),
          reason: "why",
          detail: %{"roles" => ["role:a"]}
        })
      )
  end

  defp list(network, filters \\ %{}),
    do: EctoAdminLog.list(network, Map.put_new(filters, :limit, 20))

  test "ADM4 entries round-trip per network, newest first, with every filter" do
    record("acme", "member.added", "ana", "luis", 0)
    record("acme", "role.assigned", "ana", "eva", 60)
    record("acme", "member.removed", "eva", "luis", 120)
    record("globex", "member.added", "ana", "luis", 0)

    assert [removed, assigned, added] = list("acme")
    assert removed.event == "member.removed"

    assert %{by: "ana", on: "eva", reason: "why", detail: %{"roles" => ["role:a"]}} = assigned
    assert DateTime.compare(added.at, @at) == :eq

    assert list("acme", %{actor_id: "eva"}) == [removed, assigned]
    assert list("acme", %{event: "member.added"}) == [added]
    assert list("acme", %{from: assigned.at}) == [removed, assigned]
    assert list("acme", %{until: assigned.at}) == [assigned, added]
    assert list("acme", %{before: Map.take(assigned, [:at, :id])}) == [added]
    assert list("acme", %{limit: 1}) == [removed]
    assert EctoAdminLog.get("acme", removed.id) == removed
    assert EctoAdminLog.get("globex", removed.id) == nil
  end

  test "PG2 count is what list would give without pages" do
    record("acme", "member.added", "ana", "luis", 0)
    record("acme", "role.assigned", "ana", "eva", 60)
    record("globex", "member.added", "ana", "luis", 0)

    assert EctoAdminLog.count("acme", %{}) == 2
    assert EctoAdminLog.count("acme", %{event: "member.added", actor_id: "luis"}) == 1
    assert EctoAdminLog.count("acme", %{from: DateTime.add(@at, 30)}) == 1
  end

  test "ADM5 an event of accounts delivered twice leaves one entry" do
    event = %NetworkAdminActed{
      entry_id: "e1",
      network_id: "acme",
      event: "agent.revoked",
      by: nil,
      on: "luis",
      reason: " lost ",
      detail: %{"agentId" => "k1", "agentKind" => "key"},
      at: DateTime.to_iso8601(@at)
    }

    assert :ok = AccountsSubscriber.handle(event)
    assert :ok = AccountsSubscriber.handle(event)
    assert [%{by: "instance-admin", on: "luis", reason: "lost"}] = list("acme")
  end
end
