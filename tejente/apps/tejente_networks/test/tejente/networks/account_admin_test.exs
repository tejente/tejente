defmodule Tejente.Networks.AccountAdminTest do
  # AUTH14, AUTH15 (redesign F1): what a network needs to know to create an account with a temporary password
  # and to reset one: who may, whether the name is free, and which account a member is.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AccountAdminRole,
    AddMember,
    CheckMemberSlot,
    CreateInvitation,
    FindMemberUser,
    ListMyNetworks
  }

  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Test.{Catalog, Deps}
  alias Tejente.Shared.Actor

  @instance Actor.user(
              "root",
              ~w(networks.network.create networks.network.delete networks.membership.invite_first_admin)
            )
  @ana Actor.user("u-ana", [])
  @pedro Actor.user("u-pedro", [])

  defp add(deps, network, user, actor_id, admin) do
    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: network,
          user_id: user,
          actor_id: actor_id,
          kind: :person,
          roles: [],
          admin: admin
        },
        deps
      )
  end

  defp world do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "estudio", name: "Estudio"}, deps)
    Catalog.seed(deps, "estudio", ["role:x"])
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "globex", name: "Globex"}, deps)
    add(deps, "estudio", "u-ana", "ana", true)
    add(deps, "estudio", "u-pedro", "pedro", false)
    add(deps, "globex", "u-pedro", "pedro-g", false)
    deps
  end

  describe "AccountAdminRole" do
    test "AUTH14 only a network admin acts, not the instance account nor anybody else" do
      deps = world()

      assert {:ok, :network_admin} =
               AccountAdminRole.run(%{actor: @ana, network: "estudio"}, deps)

      assert {:error, {:forbidden, :network_admin}} =
               AccountAdminRole.run(%{actor: @instance, network: "estudio"}, deps)

      assert {:error, {:forbidden, :network_admin}} =
               AccountAdminRole.run(%{actor: @pedro, network: "estudio"}, deps)

      assert {:error, {:forbidden, :network_admin}} =
               AccountAdminRole.run(%{actor: Actor.anonymous(), network: "estudio"}, deps)
    end

    test "AUTH14 being admin of one network gives nothing in another" do
      deps = world()

      assert {:error, {:forbidden, :network_admin}} =
               AccountAdminRole.run(%{actor: @ana, network: "globex"}, deps)
    end

    test "AUTH14 a network that does not exist is not found" do
      assert {:error, _} = AccountAdminRole.run(%{actor: @ana, network: "nada"}, world())
    end
  end

  describe "CheckMemberSlot" do
    defp slot(deps, fields \\ %{}, actor \\ @ana) do
      CheckMemberSlot.run(
        Map.merge(
          %{
            actor: actor,
            network: "estudio",
            actor_id: "nuria",
            kind: :person,
            roles: ["role:x"]
          },
          fields
        ),
        deps
      )
    end

    test "AUTH14 a free name with valid fields is ok, for the admin of the network only" do
      deps = world()
      assert :ok = slot(deps)
      assert {:error, {:forbidden, :network_admin}} = slot(deps, %{}, @instance)
    end

    test "AUTH14 a name already a member's, or promised by an open invitation, is taken" do
      deps = world()
      assert {:error, :actor_taken} = slot(deps, %{actor_id: "pedro"})

      {:ok, _} =
        CreateInvitation.run(
          %{
            actor: @ana,
            network: "estudio",
            email: "n@e.es",
            actor_id: "nuria",
            kind: :person,
            roles: []
          },
          deps
        )

      assert {:error, :actor_taken} = slot(deps)
    end

    test "AUTH14 invalid names, kinds and roles are refused before anything is created" do
      deps = world()
      assert {:error, {:invalid, _, :actor_id}} = slot(deps, %{actor_id: "Not A Name!"})
      assert {:error, {:invalid, _, :kind}} = slot(deps, %{kind: :dragon})
      assert {:error, {:invalid, _, :roles}} = slot(deps, %{roles: ["no-prefix"]})
    end

    test "AUTH14 only an admin may ask" do
      deps = world()
      assert {:error, {:forbidden, :network_admin}} = slot(deps, %{}, @pedro)
    end
  end

  describe "FindMemberUser" do
    test "AUTH15 an admin finds the account of a member of their network and of no other" do
      deps = world()

      assert {:ok, "u-pedro"} =
               FindMemberUser.run(%{actor: @ana, network: "estudio", actor_id: "pedro"}, deps)

      assert {:error, {:forbidden, :network_admin}} =
               FindMemberUser.run(
                 %{actor: @instance, network: "globex", actor_id: "pedro-g"},
                 deps
               )

      assert {:error, {:not_found, _, _}} =
               FindMemberUser.run(%{actor: @ana, network: "estudio", actor_id: "pedro-g"}, deps)

      assert {:error, {:forbidden, :network_admin}} =
               FindMemberUser.run(%{actor: @ana, network: "globex", actor_id: "pedro-g"}, deps)

      assert {:error, {:forbidden, :network_admin}} =
               FindMemberUser.run(%{actor: @pedro, network: "estudio", actor_id: "ana"}, deps)
    end
  end

  test "AUTH15 the networks of an account are what ResetPassword is told" do
    deps = world()
    assert {:ok, [%{id: "estudio"}, %{id: "globex"}]} = ListMyNetworks.run("u-pedro", deps)
    assert {:ok, [%{id: "estudio"}]} = ListMyNetworks.run("u-ana", deps)
  end
end
