defmodule Tejente.Networks.Postgres.RoleAssignmentTest do
  @moduledoc "SPRINT-030: the Ecto adapter keeps per-role end dates and reasons and the assignment history."
  use Tejente.Networks.Test.DataCase, async: true

  alias Tejente.Networks.Memberships.Domain.Membership

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.EctoMembershipRepository,
    as: MemberRepo

  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}

  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository,
    as: NetworkRepo

  @moduletag :postgres

  @until ~U[2027-01-01 00:00:00.000000Z]
  @at ~U[2026-12-18 10:00:00.000000Z]

  defp network(id) do
    {network, _events} = Network.create(NetworkId.new!(id), String.capitalize(id))
    :ok = NetworkRepo.save(network)
  end

  test "SPRINT-030 role_until and role_reason survive save and update; history round-trips per network" do
    network("acme")
    network("globex")

    {:ok, member} =
      Membership.new(%{
        user_id: "u1",
        network_id: "acme",
        actor_id: "ana",
        kind: :person,
        roles: ["role:reader", "role:writer"],
        role_until: %{"role:reader" => @until},
        role_reason: %{"role:reader" => "Consultancy"}
      })

    assert :ok = MemberRepo.save(member)
    loaded = MemberRepo.search("u1", "acme")
    assert loaded.roles == ["role:reader", "role:writer"]
    assert loaded.role_until == %{"role:reader" => @until}
    assert loaded.role_reason == %{"role:reader" => "Consultancy"}

    assert :ok =
             MemberRepo.update(%{
               loaded
               | roles: ["role:writer"],
                 role_until: %{},
                 role_reason: %{}
             })

    assert %{roles: ["role:writer"], role_until: %{}, role_reason: %{}} =
             MemberRepo.search("u1", "acme")

    entry = %{
      network_id: "acme",
      actor_id: "ana",
      role_id: "role:reader",
      action: "granted",
      by: "root",
      reason: "Consultancy",
      until: @until,
      request_id: "req-1",
      at: @at
    }

    assert :ok = MemberRepo.record_assignment(entry)
    assert {:error, :duplicate_request} = MemberRepo.record_assignment(entry)

    assert :ok =
             MemberRepo.record_assignment(%{
               entry
               | action: "revoked",
                 role_id: "role:writer",
                 request_id: nil,
                 until: nil,
                 reason: "Done"
             })

    assert [
             %{action: "revoked", role_id: "role:writer", reason: "Done"},
             %{action: "granted", role_id: "role:reader", request_id: "req-1"}
           ] = MemberRepo.assignment_history("acme")

    assert %{action: "granted", request_id: "req-1"} =
             MemberRepo.assignment_request("acme", "req-1")

    assert [%{role_id: "role:reader"}] =
             MemberRepo.assignment_history("acme", role_id: "role:reader")

    assert [%{action: "granted"}] =
             MemberRepo.assignment_history("acme", actor_id: "ana", role_id: "role:reader")

    assert MemberRepo.assignment_history("globex") == []

    # deleting the network purges its history too
    assert :ok = MemberRepo.delete_all("acme")
    assert MemberRepo.assignment_history("acme") == []
    assert MemberRepo.list("acme") == []
  end
end
