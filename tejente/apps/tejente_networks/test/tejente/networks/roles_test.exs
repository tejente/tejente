defmodule Tejente.Networks.RolesTest do
  # RO1-RO3, RO5, RO8: the role catalog of a network and what it governs.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AddMember,
    CheckMemberSlot,
    CreateInvitation,
    UpdateMember
  }

  alias Tejente.Networks.Networks.Application.CreateNetwork

  alias Tejente.Networks.Roles.Application.{
    CreateRole,
    DeleteRole,
    GetRole,
    ListRoles,
    UpdateRole
  }

  alias Tejente.Networks.Roles.Domain.Role
  alias Tejente.Networks.Settings.Application.{CreateArea, UpdateArea}
  alias Tejente.Networks.Test.{Catalog, Deps}
  alias Tejente.NetworksContracts.{RoleCreated, RoleDeleted, RoleUpdated}
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @manage ~w(networks.role.manage networks.role.read)
  @ana Actor.user("u-ana", @manage)
  @luis Actor.user("u-luis", @manage)

  defp world do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "estudio", name: "Estudio"}, deps)

    for {user, actor, admin} <- [{"u-ana", "ana", true}, {"u-luis", "luis", false}] do
      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: "estudio",
            user_id: user,
            actor_id: actor,
            kind: :person,
            roles: [],
            admin: admin
          },
          deps
        )
    end

    deps
  end

  defp create(deps, name, description \\ nil),
    do:
      CreateRole.run(
        %{actor: @ana, network: "estudio", name: name, description: description},
        deps
      )

  defp events(deps), do: deps.event_bus.published()

  describe "RO1 the admin keeps the catalog" do
    test "RO1 creating a role gives it an id from its name, once" do
      deps = world()

      assert {:ok,
              %{id: "role:jefatura-de-obra", name: "Jefatura de obra", description: "Dirige"}} =
               create(deps, "  Jefatura de obra ", "Dirige")

      assert %Role{id: "role:jefatura-de-obra"} =
               deps.roles.get("estudio", "role:jefatura-de-obra")

      assert {:error, {:already_exists, Role, "role:jefatura-de-obra"}} =
               create(deps, "jefatura DE obra")

      assert {:error, {:already_exists, Role, "role:direccion"}} =
               create(deps, "Dirección") && create(deps, "direccion")
    end

    test "RO1 a name that gives no slug or is too long is refused" do
      deps = world()
      assert {:error, {:invalid, Role, :name}} = create(deps, "¿¿??")
      assert {:error, {:invalid, Role, :name}} = create(deps, "  ")
      assert {:error, {:invalid, Role, :name}} = create(deps, String.duplicate("a", 61))

      assert {:error, {:invalid, Role, :description}} =
               create(deps, "Ok", String.duplicate("a", 501))
    end

    test "RO1 editing changes the name and the description, never the id" do
      deps = world()
      {:ok, %{id: id}} = create(deps, "Socio")

      assert {:ok, %{id: ^id, name: "Socia fundadora", description: "Dueña"}} =
               UpdateRole.run(
                 %{
                   actor: @ana,
                   network: "estudio",
                   role_id: id,
                   name: "Socia fundadora",
                   description: "Dueña"
                 },
                 deps
               )

      assert {:ok, %{name: "Socia fundadora", description: nil}} =
               UpdateRole.run(
                 %{actor: @ana, network: "estudio", role_id: id, description: ""},
                 deps
               )

      assert {:error, {:not_found, Role, "role:nope"}} =
               UpdateRole.run(
                 %{actor: @ana, network: "estudio", role_id: "role:nope", name: "X"},
                 deps
               )
    end

    test "RO1 only the admin of that network lists, creates, edits and deletes" do
      deps = world()
      {:ok, %{id: id}} = create(deps, "Socio")
      base = %{actor: @luis, network: "estudio"}

      assert {:error, {:forbidden, :network_admin}} = ListRoles.run(base, deps)

      assert {:error, {:forbidden, :network_admin}} =
               GetRole.run(Map.put(base, :role_id, id), deps)

      assert {:error, {:forbidden, :network_admin}} =
               CreateRole.run(Map.put(base, :name, "Otro"), deps)

      assert {:error, {:forbidden, :network_admin}} =
               UpdateRole.run(Map.merge(base, %{role_id: id, name: "Otro"}), deps)

      assert {:error, {:forbidden, :network_admin}} =
               DeleteRole.run(Map.put(base, :role_id, id), deps)

      assert deps.roles.get("estudio", id)

      # the instance admin belongs to no network and does not administer its roles either
      assert {:error, _} =
               CreateRole.run(
                 %{actor: Actor.user("root", @manage), network: "estudio", name: "Otro"},
                 deps
               )

      # no permission, no way in, even for an admin
      assert {:error, {:forbidden, "networks.role.manage"}} =
               CreateRole.run(
                 %{actor: Actor.user("u-ana", []), network: "estudio", name: "Otro"},
                 deps
               )
    end

    test "RO1 a member of another network is refused" do
      deps = world()
      {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "otra", name: "Otra"}, deps)

      assert {:error, {:forbidden, :network_admin}} =
               CreateRole.run(%{actor: @ana, network: "otra", name: "Socio"}, deps)
    end

    test "RO1 the list gives each role with who holds it and where the areas use it" do
      deps = world()
      {:ok, %{id: site}} = create(deps, "Site manager", "Obra")
      {:ok, %{id: quality}} = create(deps, "Quality")
      {:ok, _} = create(deps, "Unused")

      {:ok, _} =
        CreateArea.run(
          %{
            actor: @ana,
            network: "estudio",
            area: %{
              "id" => "building",
              "owner" => site,
              "steward" => quality,
              "policy" => %{"delegations" => [%{"to" => quality, "actions" => ["renew"]}]}
            }
          },
          deps
        )

      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: "estudio",
            user_id: "u-eva",
            actor_id: "eva",
            kind: :person,
            roles: [site]
          },
          deps
        )

      assert {:ok, all} = ListRoles.run(%{actor: @ana, network: "estudio"}, deps)

      # a network is born with the template roles (RP4); what is asserted here are the ones of this test
      list = Enum.reject(all, & &1.template)

      assert [
               %{id: ^quality, holders: 0, owned: 0, stewarded: 1, delegated: 1},
               %{
                 id: ^site,
                 name: "Site manager",
                 description: "Obra",
                 holders: 1,
                 owned: 1,
                 stewarded: 0
               },
               %{id: "role:unused", holders: 0, owned: 0, stewarded: 0, delegated: 0}
             ] = list
    end

    test "RO1 a role page says who holds it and which areas it answers for" do
      deps = world()
      {:ok, %{id: site}} = create(deps, "Site manager")

      {:ok, _} =
        CreateArea.run(
          %{actor: @ana, network: "estudio", area: %{"id" => "building", "owner" => site}},
          deps
        )

      {:ok, _} =
        UpdateMember.run(
          %{actor: @ana, network: "estudio", actor_id: "luis", add_roles: [site]},
          deps
        )

      assert {:ok,
              %{
                role: %{id: ^site},
                holders: [%{actor_id: "luis", name: "luis"}],
                areas: [%{id: "building", owner: true, steward: false, delegated: false}],
                without_holders: false
              }} = GetRole.run(%{actor: @ana, network: "estudio", role_id: site}, deps)
    end
  end

  describe "RO2 deleting" do
    test "RO2 an unused role is deleted" do
      deps = world()
      {:ok, %{id: id}} = create(deps, "Socio")
      assert :ok = DeleteRole.run(%{actor: @ana, network: "estudio", role_id: id}, deps)
      assert deps.roles.get("estudio", id) == nil

      assert {:error, {:not_found, Role, ^id}} =
               DeleteRole.run(%{actor: @ana, network: "estudio", role_id: id}, deps)
    end

    test "RO2 a role someone holds or an area uses is not deleted, and the error says which" do
      deps = world()
      {:ok, %{id: id}} = create(deps, "Socio")

      {:ok, _} =
        UpdateMember.run(
          %{actor: @ana, network: "estudio", actor_id: "luis", add_roles: [id]},
          deps
        )

      {:ok, _} =
        CreateArea.run(
          %{
            actor: @ana,
            network: "estudio",
            area: %{
              "id" => "legal",
              "owner" => id,
              "policy" => %{"delegations" => [%{"to" => id, "actions" => ["renew"]}]}
            }
          },
          deps
        )

      assert {:error, {:role_in_use, %{members: ["luis"], areas: ["legal"], invitations: []}}} =
               DeleteRole.run(%{actor: @ana, network: "estudio", role_id: id}, deps)

      assert deps.roles.get("estudio", id)
    end

    test "RO2 an open invitation that carries the role also keeps it" do
      deps = world()
      {:ok, %{id: id}} = create(deps, "Socio")

      {:ok, _} =
        CreateInvitation.run(
          %{
            actor: @ana,
            network: "estudio",
            email: "n@x.es",
            actor_id: "nuria",
            kind: :person,
            roles: [id],
            admin: false
          },
          deps
        )

      assert {:error, {:role_in_use, %{invitations: ["nuria"]}}} =
               DeleteRole.run(%{actor: @ana, network: "estudio", role_id: id}, deps)
    end

    test "RO2 once nobody has it any more it can go" do
      deps = world()
      {:ok, %{id: id}} = create(deps, "Socio")

      {:ok, _} =
        UpdateMember.run(
          %{actor: @ana, network: "estudio", actor_id: "luis", add_roles: [id]},
          deps
        )

      assert {:error, {:role_in_use, _}} =
               DeleteRole.run(%{actor: @ana, network: "estudio", role_id: id}, deps)

      {:ok, _} =
        UpdateMember.run(
          %{actor: @ana, network: "estudio", actor_id: "luis", remove_roles: [id]},
          deps
        )

      assert :ok = DeleteRole.run(%{actor: @ana, network: "estudio", role_id: id}, deps)
    end
  end

  describe "RO3 only catalog roles are assigned" do
    test "RO3 an invitation with a role outside the catalog is refused, a catalog one is accepted" do
      deps = world()

      invite =
        &CreateInvitation.run(
          Map.merge(
            %{
              actor: @ana,
              network: "estudio",
              email: "n@x.es",
              actor_id: "nuria",
              kind: :person,
              admin: false
            },
            &1
          ),
          deps
        )

      assert {:error, {:role_not_in_catalog, ["role:ghost"]}} = invite.(%{roles: ["role:ghost"]})
      assert {:error, {:invalid, _, :roles}} = invite.(%{roles: ["ghost"]})
      {:ok, _} = create(deps, "Ghost")
      assert {:ok, _} = invite.(%{roles: ["role:ghost"]})
    end

    test "RO3 the sign-up with a password checks the slot before creating anything" do
      deps = world()

      assert {:error, {:role_not_in_catalog, ["role:ghost"]}} =
               CheckMemberSlot.run(
                 %{
                   actor: @ana,
                   network: "estudio",
                   actor_id: "nuria",
                   kind: :person,
                   roles: ["role:ghost"]
                 },
                 deps
               )

      Catalog.seed(deps, "estudio", ["role:ghost"])

      assert :ok =
               CheckMemberSlot.run(
                 %{
                   actor: @ana,
                   network: "estudio",
                   actor_id: "nuria",
                   kind: :person,
                   roles: ["role:ghost"]
                 },
                 deps
               )
    end

    test "RO3 adding a member refuses a role outside the catalog" do
      deps = world()

      add =
        &AddMember.run(
          Map.merge(
            %{
              actor: Actor.system(),
              network: "estudio",
              user_id: "u-n",
              actor_id: "nuria",
              kind: :person
            },
            &1
          ),
          deps
        )

      assert {:error, {:role_not_in_catalog, ["role:ghost"]}} = add.(%{roles: ["role:ghost"]})
      assert deps.memberships.search("u-n", "estudio") == nil
      Catalog.seed(deps, "estudio", ["role:ghost"])
      assert :ok = add.(%{roles: ["role:ghost"]})
    end

    test "RO3 editing a member refuses a role outside the catalog, whichever way it is given" do
      deps = world()
      cmd = %{actor: @ana, network: "estudio", actor_id: "luis"}

      assert {:error, {:role_not_in_catalog, ["role:ghost"]}} =
               UpdateMember.run(Map.put(cmd, :roles, ["role:ghost"]), deps)

      assert {:error, {:role_not_in_catalog, ["role:ghost"]}} =
               UpdateMember.run(Map.put(cmd, :add_roles, ["role:ghost"]), deps)

      assert deps.memberships.search("u-luis", "estudio").roles == []
      # taking a role away needs no catalog
      assert {:ok, _} = UpdateMember.run(Map.put(cmd, :remove_roles, ["role:ghost"]), deps)
    end

    test "RO3 the owner, the steward and the delegate of an area must be in the catalog" do
      deps = world()
      Catalog.seed(deps, "estudio", ["role:site-manager"])
      area = %{"id" => "building", "owner" => "role:site-manager"}

      assert {:error, {:role_not_in_catalog, ["role:ghost"]}} =
               CreateArea.run(
                 %{actor: @ana, network: "estudio", area: Map.put(area, "steward", "role:ghost")},
                 deps
               )

      assert {:error, {:role_not_in_catalog, ["role:ghost"]}} =
               CreateArea.run(
                 %{
                   actor: @ana,
                   network: "estudio",
                   area:
                     Map.put(area, "policy", %{
                       "delegations" => [%{"to" => "role:ghost", "actions" => ["renew"]}]
                     })
                 },
                 deps
               )

      assert {:ok, _} = CreateArea.run(%{actor: @ana, network: "estudio", area: area}, deps)

      assert {:error, {:role_not_in_catalog, ["role:ghost"]}} =
               UpdateArea.run(
                 %{
                   actor: @ana,
                   network: "estudio",
                   area_id: "building",
                   changes: %{"owner" => "role:ghost"}
                 },
                 deps
               )

      # a delegation to an actor (not a role) is not a catalog matter
      assert {:ok, _} =
               UpdateArea.run(
                 %{
                   actor: @ana,
                   network: "estudio",
                   area_id: "building",
                   changes: %{
                     "policy" => %{
                       "delegations" => [%{"to" => "agent:prices", "actions" => ["renew"]}]
                     }
                   }
                 },
                 deps
               )
    end

    test "RO3 the roles of the areas a network is created with are in its catalog" do
      deps = Deps.networks()

      {:ok, _} =
        CreateNetwork.run(
          %{
            actor: @instance,
            id: "estudio",
            name: "Estudio",
            settings: %{areas: [%{"id" => "a", "owner" => "role:boss", "steward" => "role:qa"}]}
          },
          deps
        )

      # beside the template roles it is born with (RP4)
      assert ["role:boss", "role:qa"] =
               deps.roles.list("estudio")
               |> Enum.reject(& &1.template)
               |> Enum.map(& &1.id)
               |> Enum.sort()
    end
  end

  describe "RO5 events" do
    test "RO5 creating, editing and deleting publish an event with ids only" do
      deps = world()
      {:ok, %{id: id}} = create(deps, "Socio")

      {:ok, _} =
        UpdateRole.run(%{actor: @ana, network: "estudio", role_id: id, name: "Socia"}, deps)

      # nothing changed, nothing announced
      {:ok, _} =
        UpdateRole.run(%{actor: @ana, network: "estudio", role_id: id, name: "Socia"}, deps)

      :ok = DeleteRole.run(%{actor: @ana, network: "estudio", role_id: id}, deps)

      roles =
        Enum.filter(
          events(deps),
          &match?(%mod{} when mod in [RoleCreated, RoleUpdated, RoleDeleted], &1)
        )

      assert [
               %RoleCreated{network_id: "estudio", role_id: ^id},
               %RoleUpdated{network_id: "estudio", role_id: ^id},
               %RoleDeleted{network_id: "estudio", role_id: ^id}
             ] = roles
    end
  end

  describe "RO8 an area with nobody" do
    test "RO8 taking the role from the last person is allowed and the role page warns" do
      deps = world()
      {:ok, %{id: id}} = create(deps, "Socio")

      {:ok, _} =
        CreateArea.run(
          %{actor: @ana, network: "estudio", area: %{"id" => "legal", "owner" => id}},
          deps
        )

      {:ok, _} =
        UpdateMember.run(
          %{actor: @ana, network: "estudio", actor_id: "luis", add_roles: [id]},
          deps
        )

      assert {:ok, %{without_holders: false}} =
               GetRole.run(%{actor: @ana, network: "estudio", role_id: id}, deps)

      assert {:ok, %{roles: []}} =
               UpdateMember.run(
                 %{actor: @ana, network: "estudio", actor_id: "luis", remove_roles: [id]},
                 deps
               )

      assert {:ok, %{holders: [], without_holders: true, areas: [%{id: "legal"}]}} =
               GetRole.run(%{actor: @ana, network: "estudio", role_id: id}, deps)
    end
  end

  test "RO1 the slug of a name drops accents and symbols" do
    assert {:ok, "role:direccion-y-gestion"} = Role.id_for("Dirección y   gestión!")
    assert {:ok, "role:a-b"} = Role.id_for("A/B")
  end
end
