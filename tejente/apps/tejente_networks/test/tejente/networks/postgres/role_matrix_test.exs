defmodule Tejente.Networks.Postgres.RoleMatrixTest do
  @moduledoc "RP4, RP8, RP10: the Ecto adapter of the matrix and history, and the template roles of existing networks."
  use Tejente.Networks.Test.DataCase, async: true

  alias Tejente.Networks.Memberships.Domain.Membership

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.EctoMembershipRepository,
    as: MemberRepo

  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}

  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository,
    as: NetworkRepo

  alias Tejente.Networks.Roles.Domain.Role
  alias Tejente.Networks.Roles.Infrastructure.Persistence.EctoRoleRepository, as: RoleRepo
  alias Tejente.Networks.Roles.Infrastructure.TemplateBackfill
  alias Tejente.Networks.Settings.Domain.Settings

  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoSettingsRepository,
    as: SettingsRepo

  @moduletag :postgres

  defp network(id) do
    {network, _events} = Network.create(NetworkId.new!(id), String.capitalize(id))
    :ok = NetworkRepo.save(network)
    id
  end

  defp ids(network), do: network |> RoleRepo.list() |> Enum.map(& &1.id) |> Enum.sort()

  test "RP4 existing networks get the templates, without touching a role that exists or is in use, twice" do
    network("plain")
    network("busy")

    mine = %Role{network_id: "busy", id: "role:admin", name: "Jefes", description: "Mine"}
    :ok = RoleRepo.save(mine)
    # another id under the name a template would take
    :ok = RoleRepo.save(%Role{network_id: "busy", id: "role:lectores", name: "reader"})

    # held by somebody, though not in the catalog, and named as the audience of an area
    {:ok, member} =
      Membership.new(%{
        user_id: "u1",
        network_id: "busy",
        actor_id: "ana",
        kind: :person,
        roles: ["role:member"]
      })

    :ok = MemberRepo.save(member)

    :ok =
      SettingsRepo.save(
        Settings.new("busy", %{
          areas: [
            %{
              "id" => "a",
              "owner" => "role:admin",
              "policy" => %{"defaultVisibility" => "role:external-collaborator"}
            }
          ]
        })
      )

    assert TemplateBackfill.run() == 4
    assert TemplateBackfill.run() == 0

    assert ids("plain") ==
             ~w(role:admin role:external-collaborator role:member role:reader)

    # nothing that existed or was in use got a template
    assert ids("busy") == ~w(role:admin role:lectores)
    assert RoleRepo.get("busy", "role:admin") == mine

    assert %Role{template: "admin", area_scope: :all, area_level: "owner", state: :active} =
             RoleRepo.get("plain", "role:admin")
  end

  test "RP8 cells, visibility and history are kept per network and go with it" do
    network("acme")
    network("globex")
    role = %Role{network_id: "acme", id: "role:x", name: "X"}
    :ok = RoleRepo.save(role)

    :ok = RoleRepo.put_cell("acme", "role:x", "a", "read")
    :ok = RoleRepo.put_cell("acme", "role:x", "a", "decide")
    :ok = RoleRepo.put_cell("acme", "role:x", "b", "read")
    :ok = RoleRepo.put_cell("acme", "role:x", "b", nil)
    :ok = RoleRepo.put_visibility("acme", "a", "open")
    :ok = RoleRepo.put_visibility("acme", "a", "discoverable")

    assert RoleRepo.cells("acme") == %{{"role:x", "a"} => "decide"}
    assert RoleRepo.visibility("acme") == %{"a" => "discoverable"}
    assert RoleRepo.cells("globex") == %{}

    entry = %{
      network_id: "acme",
      role_id: "role:x",
      actor_id: "ana",
      action: "created",
      reason: nil,
      changes: %{"name" => "X"},
      request_id: "r1",
      at: DateTime.utc_now()
    }

    :ok = RoleRepo.record(entry)
    assert {:error, :duplicate_request} = RoleRepo.record(entry)
    :ok = RoleRepo.record(%{entry | action: "archived", request_id: nil})
    :ok = RoleRepo.record(%{entry | action: "updated", request_id: nil})

    assert Enum.map(RoleRepo.history("acme", "role:x", 2), & &1.action) == ["updated", "archived"]
    assert %{action: "created", changes: %{"name" => "X"}} = RoleRepo.request("acme", "r1")

    now = DateTime.utc_now()
    :ok = RoleRepo.update(%{role | state: :archived, archived_at: now})
    assert %{state: :archived, archived_at: ^now} = RoleRepo.get("acme", "role:x")

    :ok = RoleRepo.delete("acme", "role:x")
    assert RoleRepo.cells("acme") == %{}

    :ok = RoleRepo.delete_all("acme")
    assert RoleRepo.visibility("acme") == %{}
    assert RoleRepo.history("acme", "role:x", 10) == []
  end
end
