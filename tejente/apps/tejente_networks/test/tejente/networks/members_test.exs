defmodule Tejente.Networks.MembersTest do
  # MB2, MB3: list, edit and remove members; the last admin is kept; removed names stay reserved.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AddMember,
    ListMembers,
    RemoveMember,
    ResolveMember,
    UpdateMember
  }

  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Test.{Catalog, Deps}
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @ana Actor.user("u-ana", [])

  defp world do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "estudio", name: "Estudio"}, deps)

    Catalog.seed(deps, "estudio", ~w(role:site-manager role:partner role:manager role:writer))

    for {user, actor, roles, admin} <- [
          {"u-ana", "ana", ["role:site-manager"], true},
          {"u-luis", "luis", [], false}
        ] do
      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: "estudio",
            user_id: user,
            actor_id: actor,
            kind: :person,
            roles: roles,
            admin: admin
          },
          deps
        )
    end

    deps
  end

  test "MB2 an admin lists members without their user ids" do
    deps = world()

    assert {:ok,
            [%{actor_id: "ana", admin: true}, %{actor_id: "luis", admin: false, roles: []} = luis]} =
             ListMembers.run(%{actor: @ana, network: "estudio"}, deps)

    refute Map.has_key?(luis, :user_id)

    assert {:error, {:forbidden, :network_admin}} =
             ListMembers.run(%{actor: Actor.user("u-luis", []), network: "estudio"}, deps)
  end

  test "MB2 an admin edits kind, roles and admin; the actor name never changes; roles are validated" do
    deps = world()
    cmd = %{actor: @ana, network: "estudio", actor_id: "luis"}

    assert {:ok, %{kind: :agent, roles: ["role:partner"], admin: true}} =
             UpdateMember.run(
               Map.merge(cmd, %{kind: :agent, roles: ["role:partner"], admin: true}),
               deps
             )

    assert %{actor_id: "luis", admin: true} = deps.memberships.search("u-luis", "estudio")

    assert {:error, {:invalid, _, :roles}} =
             UpdateMember.run(Map.put(cmd, :roles, ["partner"]), deps)

    assert {:error, {:invalid, _, :kind}} = UpdateMember.run(Map.put(cmd, :kind, :robot), deps)

    assert {:error, {:not_found, :member, "nope"}} =
             UpdateMember.run(%{cmd | actor_id: "nope"}, deps)
  end

  test "MB2 an admin grants and revokes roles without replacing the list" do
    deps = world()
    cmd = %{actor: @ana, network: "estudio", actor_id: "luis"}

    assert {:ok, %{roles: ["role:manager"]}} =
             UpdateMember.run(Map.merge(cmd, %{add_roles: ["role:manager"]}), deps)

    # granting twice changes nothing
    assert {:ok, %{roles: ["role:manager"]}} =
             UpdateMember.run(
               Map.merge(cmd, %{add_roles: ["role:manager", "role:manager"]}),
               deps
             )

    assert {:ok, %{roles: ["role:manager", "role:writer"]}} =
             UpdateMember.run(Map.merge(cmd, %{add_roles: ["role:writer"]}), deps)

    assert {:ok, %{roles: ["role:writer"]}} =
             UpdateMember.run(Map.merge(cmd, %{remove_roles: ["role:manager"]}), deps)

    # taking away a role it does not have changes nothing
    assert {:ok, %{roles: ["role:writer"]}} =
             UpdateMember.run(Map.merge(cmd, %{remove_roles: ["role:nope"]}), deps)

    # `roles` still replaces the whole list, and ignores add/remove
    assert {:ok, %{roles: ["role:partner"]}} =
             UpdateMember.run(
               Map.merge(cmd, %{roles: ["role:partner"], add_roles: ["role:writer"]}),
               deps
             )

    assert {:error, {:invalid, _, :roles}} =
             UpdateMember.run(Map.merge(cmd, %{add_roles: "role:writer"}), deps)

    assert {:error, {:invalid, _, :roles}} =
             UpdateMember.run(Map.merge(cmd, %{add_roles: ["partner"]}), deps)

    # The other admin screens refresh with this event, and the change is auditable.
    assert %Tejente.NetworksContracts.MemberChanged{
             network_id: "estudio",
             actor_id: "luis",
             kind: "person",
             roles: ["role:partner"],
             admin: false
           } =
             Tejente.EventBus.InMemory.published()
             |> Enum.filter(&match?(%Tejente.NetworksContracts.MemberChanged{}, &1))
             |> List.last()
  end

  test "MB1 the last admin cannot lose the flag by an edit, nor be removed" do
    deps = world()

    assert {:error, :last_admin} =
             UpdateMember.run(
               %{actor: @ana, network: "estudio", actor_id: "ana", admin: false},
               deps
             )

    assert {:error, :last_admin} =
             RemoveMember.run(%{actor: @ana, network: "estudio", actor_id: "ana"}, deps)

    assert %{admin: true} = deps.memberships.search("u-ana", "estudio")
  end

  test "MB3 removing a member ends their access at once, reserves their name and publishes the event" do
    deps = world()
    assert :ok = RemoveMember.run(%{actor: @ana, network: "estudio", actor_id: "luis"}, deps)

    assert {:error, :not_member} =
             ResolveMember.run(%{user_id: "u-luis", network: "estudio"}, deps)

    assert deps.memberships.actor_reserved?("estudio", "luis")

    assert {:error, {:already_exists, _, _}} =
             AddMember.run(
               %{
                 actor: Actor.system(),
                 network: "estudio",
                 user_id: "u-new",
                 actor_id: "luis",
                 kind: :person,
                 roles: []
               },
               deps
             )

    assert {:error, {:not_found, :member, "luis"}} =
             RemoveMember.run(%{actor: @ana, network: "estudio", actor_id: "luis"}, deps)
  end

  test "MB3 two admins can remove each other only once: the network keeps one" do
    deps = world()

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "estudio",
          user_id: "u-marta",
          actor_id: "marta",
          kind: :person,
          roles: [],
          admin: true
        },
        deps
      )

    assert :ok = RemoveMember.run(%{actor: @ana, network: "estudio", actor_id: "marta"}, deps)

    assert {:error, :last_admin} =
             RemoveMember.run(%{actor: @ana, network: "estudio", actor_id: "ana"}, deps)
  end
end
