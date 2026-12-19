defmodule Tejente.Networks.Postgres.RolesTest do
  @moduledoc "RO1, RO4: the Ecto adapter of the role catalog and the backfill of the roles already in use."
  use Tejente.Networks.Test.DataCase, async: true

  alias Tejente.Networks.Memberships.Domain.{Invitation, Membership}

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.EctoInvitationRepository,
    as: InvitationRepo

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.EctoMembershipRepository,
    as: MemberRepo

  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}

  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository,
    as: NetworkRepo

  alias Tejente.Networks.Roles.Domain.Role
  alias Tejente.Networks.Roles.Infrastructure.Backfill
  alias Tejente.Networks.Roles.Infrastructure.Persistence.EctoRoleRepository, as: RoleRepo
  alias Tejente.Networks.Settings.Domain.Settings

  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoSettingsRepository,
    as: SettingsRepo

  @moduletag :postgres

  defp network(id) do
    {network, _events} = Network.create(NetworkId.new!(id), String.capitalize(id))
    :ok = NetworkRepo.save(network)
  end

  test "RO1 roles are saved, found, listed by name, renamed and deleted per network" do
    network("acme")
    network("globex")
    ana = %Role{network_id: "acme", id: "role:ana", name: "Zeta", description: "Last"}
    :ok = RoleRepo.save(ana)
    :ok = RoleRepo.save(%Role{network_id: "acme", id: "role:b", name: "Alfa"})
    :ok = RoleRepo.save(%Role{network_id: "globex", id: "role:ana", name: "Zeta"})

    assert RoleRepo.get("acme", "role:ana") == ana
    assert RoleRepo.get("acme", "role:nope") == nil
    assert Enum.map(RoleRepo.list("acme"), & &1.id) == ["role:b", "role:ana"]
    assert {:error, {:already_exists, Role, "role:ana"}} = RoleRepo.save(ana)

    assert {:error, {:already_exists, Role, "role:other"}} =
             RoleRepo.save(%Role{network_id: "acme", id: "role:other", name: "zeta"})

    assert :ok = RoleRepo.update(%{ana | name: "Omega", description: nil})
    assert %{name: "Omega", description: nil} = RoleRepo.get("acme", "role:ana")
    assert {:error, :not_found} = RoleRepo.update(%{ana | id: "role:nope"})

    assert :ok = RoleRepo.delete("acme", "role:ana")
    assert {:error, :not_found} = RoleRepo.delete("acme", "role:ana")
    assert RoleRepo.get("globex", "role:ana")
    assert :ok = RoleRepo.delete_all("acme")
    assert RoleRepo.list("acme") == []
    assert [%{id: "role:ana"}] = RoleRepo.list("globex")
  end

  test "RO4 the backfill catalogs the roles of members, open invitations and areas, and can run twice" do
    network("acme")
    network("globex")

    :ok =
      SettingsRepo.save(
        Settings.new("acme", %{
          areas: [
            %{
              "id" => "building",
              "owner" => "role:site-manager",
              "steward" => "role:quality",
              "policy" => %{
                "delegations" => [
                  %{"to" => "role:editor", "actions" => ["renew"]},
                  %{"to" => "agent:prices", "actions" => ["renew"]}
                ]
              }
            },
            %{"id" => "roofs", "parent" => "building", "owner" => "role:site-manager"}
          ]
        })
      )

    {:ok, member} =
      Membership.new(%{
        user_id: "u1",
        network_id: "acme",
        actor_id: "ana",
        kind: :person,
        roles: ["role:partner", "role:site-manager"]
      })

    :ok = MemberRepo.save(member)

    now = DateTime.utc_now()

    issue =
      &Invitation.issue(
        Map.merge(%{network_id: "acme", kind: :person, created_by: "ana"}, &1),
        &2
      )

    {:ok, open, _} = issue.(%{email: "a@x.es", actor_id: "nuria", roles: ["role:invited"]}, now)

    {:ok, old, _} =
      issue.(
        %{email: "b@x.es", actor_id: "luis", roles: ["role:expired"]},
        DateTime.add(now, -30 * 86_400)
      )

    :ok = InvitationRepo.save(open)
    :ok = InvitationRepo.save(old)

    # the network already has one of them, with its own name: it is left as it is
    :ok =
      RoleRepo.save(%Role{
        network_id: "acme",
        id: "role:partner",
        name: "Socio",
        description: "Mine"
      })

    assert 4 = Backfill.run()
    assert 0 = Backfill.run()

    assert [
             {"role:editor", "Editor"},
             {"role:invited", "Invited"},
             {"role:partner", "Socio"},
             {"role:quality", "Quality"},
             {"role:site-manager", "Site manager"}
           ] = "acme" |> RoleRepo.list() |> Enum.map(&{&1.id, &1.name}) |> Enum.sort()

    assert %{description: "Mine"} = RoleRepo.get("acme", "role:partner")
    assert RoleRepo.list("globex") == []
  end
end
