defmodule Tejente.Networks.Postgres.ExpiryTickerTest do
  # SPRINT-030, SPRINT-051: tick/0 holds a transaction-level advisory lock while the sweep runs; another
  # node holding it makes the tick skip; the sweep closes expired roles, each network committing on its
  # own, and no lock survives the tick.
  use ExUnit.Case, async: false

  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Memberships.Infrastructure.ExpiryTicker

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.EctoMembershipRepository,
    as: MemberRepo

  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}

  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository,
    as: NetworkRepo

  alias Tejente.Networks.Shared.Infrastructure.Repo

  defmodule Clock do
    @moduledoc false
    @behaviour Tejente.Shared.Clock
    @key {__MODULE__, :now}

    @impl true
    def utc_now, do: :persistent_term.get(@key)

    def set(%DateTime{microsecond: {usec, _}} = now),
      do: :persistent_term.put(@key, %{now | microsecond: {usec, 6}})

    def clear, do: :persistent_term.erase(@key)
  end

  @now ~U[2026-12-18 10:00:00.000000Z]

  setup_all do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)

    on_exit(fn ->
      clean()
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    end)

    :ok
  end

  setup do
    original = Application.get_env(:tejente_networks, Tejente.Networks.Networks)
    Clock.set(@now)

    Application.put_env(
      :tejente_networks,
      Tejente.Networks.Networks,
      Keyword.put(original, :clock, Clock)
    )

    clean()

    on_exit(fn ->
      Clock.clear()
      Application.put_env(:tejente_networks, Tejente.Networks.Networks, original)
    end)

    :ok
  end

  # fails for the network "zeta", swept after "acme", once that one's role is already expired
  defmodule FailingBus do
    @moduledoc false
    @key {__MODULE__, :test}

    def watch(test, key), do: :persistent_term.put(@key, {test, key})

    def publish(events) do
      {test, key} = :persistent_term.get(@key)

      if Enum.any?(events, &(&1.network_id == "zeta")) do
        send(
          test,
          {:locks_during_sweep, Tejente.Networks.Postgres.ExpiryTickerTest.advisory_locks(key)}
        )

        raise "bus is down"
      end

      :ok
    end
  end

  defp clean do
    Repo.query!("""
    TRUNCATE networks.domain_events, networks.event_deliveries,
             networks.role_assignment_history, networks.role_history, networks.admin_log,
             networks.role_area_levels, networks.area_visibility, networks.roles,
             networks.invitations, networks.reserved_actors, networks.memberships,
             networks.settings, networks.networks RESTART IDENTITY CASCADE
    """)
  end

  defp world(id) do
    {network, _events} = Network.create(NetworkId.new!(id), String.capitalize(id))
    :ok = NetworkRepo.save(network)

    until = DateTime.add(@now, -60, :second)

    {:ok, member} =
      Membership.new(%{
        user_id: "u1",
        network_id: id,
        actor_id: "ana",
        kind: :person,
        roles: ["role:reader"],
        role_until: %{"role:reader" => until},
        role_reason: %{"role:reader" => "Consultancy"}
      })

    :ok = MemberRepo.save(member)
    until
  end

  def advisory_locks(key) do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND classid = 0 AND objid = $1 " <>
          "AND database = (SELECT oid FROM pg_database WHERE datname = current_database())",
        [key]
      )

    count
  end

  test "SPRINT-030 tick sweeps and leaves no lock behind" do
    until = world("acme")
    key = ExpiryTicker.lock_key()

    assert :ok = ExpiryTicker.tick()
    assert %{roles: []} = MemberRepo.search("u1", "acme")

    assert [%{action: "expired", by: "system", reason: "Consultancy", until: ^until}] =
             MemberRepo.assignment_history("acme")

    # the lock ended with the transaction of the tick
    assert advisory_locks(key) == 0
  end

  test "SPRINT-030 tick skips while another node holds the lock and sweeps once it is released" do
    until = world("acme")
    parent = self()
    key = ExpiryTicker.lock_key()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          Repo.query!("SELECT pg_advisory_xact_lock($1::bigint)", [key])
          send(parent, :held)
          receive do: (:release -> :ok)
        end)
      end)

    assert_receive :held

    assert :ok = ExpiryTicker.tick()
    assert %{roles: ["role:reader"]} = MemberRepo.search("u1", "acme")
    assert MemberRepo.assignment_history("acme") == []

    send(holder.pid, :release)
    Task.await(holder)

    assert :ok = ExpiryTicker.tick()
    assert %{roles: []} = MemberRepo.search("u1", "acme")

    assert [%{action: "expired", until: ^until}] = MemberRepo.assignment_history("acme")
    assert advisory_locks(key) == 0
  end

  test "SPRINT-051 a sweep that fails keeps the earlier networks, is logged and leaves no lock" do
    world("acme")
    world("zeta")
    key = ExpiryTicker.lock_key()

    deps = Application.get_env(:tejente_networks, Tejente.Networks.Networks)
    FailingBus.watch(self(), key)

    Application.put_env(
      :tejente_networks,
      Tejente.Networks.Networks,
      Keyword.put(deps, :event_bus, FailingBus)
    )

    log = ExUnit.CaptureLog.capture_log(fn -> assert :ok = ExpiryTicker.tick() end)

    assert log =~ "bus is down"
    assert_received {:locks_during_sweep, 1}
    # "acme" committed on its own, "zeta" rolled back
    assert %{roles: []} = MemberRepo.search("u1", "acme")
    assert [%{action: "expired"}] = MemberRepo.assignment_history("acme")
    assert %{roles: ["role:reader"]} = MemberRepo.search("u1", "zeta")
    assert MemberRepo.assignment_history("zeta") == []
    assert advisory_locks(key) == 0
  end
end
