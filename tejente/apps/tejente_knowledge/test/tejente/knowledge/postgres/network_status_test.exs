defmodule Tejente.Knowledge.Postgres.NetworkStatusTest do
  @moduledoc "B2: the projection of the networks status on PostgreSQL (TN5), fed through the subscriber."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Shared.Application.RecordNetworkStatus
  alias Tejente.Knowledge.Shared.Infrastructure.NetworkStatusSubscriber
  alias Tejente.Knowledge.Test.{Fixture, Postgres}

  alias Tejente.NetworksContracts.{
    NetworkCreated,
    NetworkDeleted,
    NetworkResumed,
    NetworkSuspended
  }

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    %{d: Postgres.world().d}
  end

  defp propose(d),
    do: Propose.run(d, "marta", Fixture.cmd(area: "projects", text: "Site minutes."))

  test "TN5 a network nobody told about is active", %{d: d} do
    assert d.network_status.status(d.scope) == :active
  end

  test "TN5 the status of a network is recorded and read back", %{d: d} do
    :ok = d.network_status.record(d.scope, :suspended)
    assert d.network_status.status(d.scope) == :suspended
    :ok = d.network_status.record(d.scope, :active)
    assert d.network_status.status(d.scope) == :active
  end

  test "TN5 the events of the networks context move the status, and deleted is final", %{d: d} do
    handle = &NetworkStatusSubscriber.handle(&1, d)

    :ok = handle.(%NetworkSuspended{network_id: "acme"})
    assert d.network_status.status(d.scope) == :suspended
    :ok = handle.(%NetworkResumed{network_id: "acme"})
    assert d.network_status.status(d.scope) == :active
    :ok = handle.(%NetworkDeleted{network_id: "acme"})
    :ok = handle.(%NetworkCreated{network_id: "acme", name: "Acme"})
    assert d.network_status.status(d.scope) == :deleted
    assert RecordNetworkStatus.run(d, :active) == :ok
  end

  test "TN5 a suspended network rejects writes and a resumed one accepts them", %{d: d} do
    assert {:ok, %{status: :published}} = propose(d)
    :ok = d.network_status.record(d.scope, :suspended)
    assert {:error, %{code: :network_suspended}} = propose(d)
    :ok = d.network_status.record(d.scope, :active)
    assert {:ok, %{status: :published}} = propose(d)
  end

  test "TN5 the subscriber builds its own deps from the network of the event" do
    d = NetworkStatusSubscriber.deps("acme")
    assert d.scope.network_id == "acme"
    assert d.network_status == Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus
  end

  test "TN5 the networks outbox delivers its events to the subscriber" do
    subscribers =
      Application.fetch_env!(:tejente_networks, Tejente.Networks.Shared.Infrastructure.Outbox)[
        :subscribers
      ]

    assert NetworkStatusSubscriber in subscribers

    assert Enum.sort(NetworkStatusSubscriber.subscribed_to()) ==
             Enum.sort([NetworkCreated, NetworkSuspended, NetworkResumed, NetworkDeleted])
  end

  test "TN11 the active networks are listed for the scheduler: suspended and deleted ones are not",
       %{d: d} do
    for {network, status} <- [
          {"n-active", :active},
          {"n-suspended", :suspended},
          {"n-deleted", :deleted}
        ] do
      :ok =
        d.network_status.record(
          Tejente.Knowledge.Shared.Domain.Scope.new(network, d.scope.handle),
          status
        )
    end

    active = d.network_status.active_networks(d.scope)
    assert "n-active" in active
    refute "n-suspended" in active
    refute "n-deleted" in active
    assert active == Enum.sort(active)
  end
end
