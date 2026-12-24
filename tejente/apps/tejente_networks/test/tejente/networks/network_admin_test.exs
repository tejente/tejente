defmodule Tejente.Networks.NetworkAdminTest do
  # MB1: the network admin flag and the rule that a network always keeps one.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{AddMember, ResolveMember, SetNetworkAdmin}
  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Test.Deps
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))

  defp world do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "estudio", name: "Estudio"}, deps)

    for {user, actor, admin} <- [
          {"u-ana", "ana", true},
          {"u-luis", "luis", false},
          {"u-marta", "marta", true}
        ] do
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

  defp user(id), do: Actor.user(id, [])

  test "MB1 the instance admin names the first admin with add_member, and resolve_member says who is admin" do
    deps = world()

    assert {:ok, %{admin: true}} =
             ResolveMember.run(%{user_id: "u-ana", network: "estudio"}, deps)

    assert {:ok, %{admin: false}} =
             ResolveMember.run(%{user_id: "u-luis", network: "estudio"}, deps)
  end

  test "MB1 an admin names and removes other admins" do
    deps = world()

    assert {:ok, %{admin: true}} =
             SetNetworkAdmin.run(
               %{actor: user("u-ana"), network: "estudio", actor_id: "luis", admin: true},
               deps
             )

    assert {:ok, %{admin: false}} =
             SetNetworkAdmin.run(
               %{actor: user("u-ana"), network: "estudio", actor_id: "marta", admin: false},
               deps
             )

    # no change is not an error
    assert {:ok, %{admin: false}} =
             SetNetworkAdmin.run(
               %{actor: user("u-ana"), network: "estudio", actor_id: "marta", admin: false},
               deps
             )
  end

  test "MB1 only an admin of that network may; not members, not the instance admin, and an agent only for one" do
    deps = world()
    cmd = %{network: "estudio", actor_id: "luis", admin: true}
    forbidden = {:error, {:forbidden, :network_admin}}

    assert forbidden == SetNetworkAdmin.run(Map.put(cmd, :actor, user("u-luis")), deps)
    assert forbidden == SetNetworkAdmin.run(Map.put(cmd, :actor, user("nobody")), deps)
    assert forbidden == SetNetworkAdmin.run(Map.put(cmd, :actor, @instance), deps)

    # ADR-035: a key acts for its owner, whose membership is read on every call.
    assert forbidden ==
             SetNetworkAdmin.run(Map.put(cmd, :actor, Actor.agent("key-2", "u-luis", [])), deps)

    assert forbidden ==
             SetNetworkAdmin.run(Map.put(cmd, :actor, Actor.agent("key-3", "u-nobody", [])), deps)

    assert forbidden == SetNetworkAdmin.run(Map.put(cmd, :actor, Actor.anonymous()), deps)

    # Promoting luis would make the next call from his key work, so it goes last.
    assert {:ok, %{admin: true}} =
             SetNetworkAdmin.run(Map.put(cmd, :actor, Actor.agent("key-1", "u-ana", [])), deps)
  end

  test "MB1 an agent loses the admin power as soon as its owner does" do
    deps = world()
    key = Actor.agent("key-1", "u-ana", [])
    cmd = %{network: "estudio", actor_id: "luis", admin: true}

    assert {:ok, _} =
             SetNetworkAdmin.run(Map.put(cmd, :actor, key), deps)

    # Any other admin can take ana's flag away; the key's next call is refused.
    assert {:ok, %{admin: false}} =
             SetNetworkAdmin.run(
               %{actor: user("u-marta"), network: "estudio", actor_id: "ana", admin: false},
               deps
             )

    assert {:error, {:forbidden, :network_admin}} ==
             SetNetworkAdmin.run(Map.put(cmd, :actor, key), deps)
  end

  test "MB1 an admin of one network cannot change another network" do
    deps = world()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "otra", name: "Otra"}, deps)

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "otra",
          user_id: "u-pepe",
          actor_id: "pepe",
          kind: :person,
          roles: []
        },
        deps
      )

    assert {:error, {:forbidden, :network_admin}} =
             SetNetworkAdmin.run(
               %{actor: user("u-ana"), network: "otra", actor_id: "pepe", admin: true},
               deps
             )
  end

  test "MB1 the last admin cannot be demoted, and an unknown member is refused" do
    deps = world()

    assert {:ok, _} =
             SetNetworkAdmin.run(
               %{actor: user("u-ana"), network: "estudio", actor_id: "marta", admin: false},
               deps
             )

    assert {:error, :last_admin} =
             SetNetworkAdmin.run(
               %{actor: user("u-ana"), network: "estudio", actor_id: "ana", admin: false},
               deps
             )

    assert {:error, {:not_found, :member, "nope"}} =
             SetNetworkAdmin.run(
               %{actor: user("u-ana"), network: "estudio", actor_id: "nope", admin: true},
               deps
             )
  end
end
