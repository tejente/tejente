defmodule Tejente.Networks.AreaVisibilityTest do
  # DS1 (ADR-068): who may set the visibility level of an area, and what whoever may not is told.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Settings.Application.UpdateAreaVisibility
  alias Tejente.Networks.Test.Deps
  alias Tejente.Shared.Actor

  @perms ~w(networks.area.manage)
  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @ana Actor.user("u-ana", @perms)
  @boss Actor.user("u-boss", @perms)
  @luis Actor.user("u-luis", @perms)

  @areas [
    %{
      "id" => "finanzas",
      "owner" => "role:boss",
      "policy" => %{"defaultVisibility" => "role:lawyer"}
    },
    %{"id" => "nominas", "parent" => "finanzas", "owner" => "role:boss"}
  ]

  defp world do
    deps = Deps.networks()

    {:ok, _} =
      CreateNetwork.run(
        %{actor: @instance, id: "estudio", name: "Estudio", settings: %{areas: @areas}},
        deps
      )

    for {user, actor, roles, admin} <- [
          {"u-ana", "ana", [], true},
          {"u-boss", "boss", ["role:boss"], false},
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

  defp set(deps, actor, area_id, visibility),
    do:
      UpdateAreaVisibility.run(
        %{actor: actor, network: "estudio", area_id: area_id, visibility: visibility},
        deps
      )

  test "DS1 the owner of the area and the admin of the network set it" do
    deps = world()

    assert {:ok, %{visibility: "discoverable", area: %{"id" => "finanzas"}}} =
             set(deps, @boss, "finanzas", "discoverable")

    assert {:ok, %{visibility: "invisible"}} = set(deps, @ana, "finanzas", "invisible")
  end

  test "DS1 a sub-area is never more open than its parent" do
    deps = world()
    assert {:ok, _} = set(deps, @boss, "finanzas", "invisible")

    assert {:error, {:invalid_matrix, {:visibility_above_parent, "nominas", "finanzas", _}}} =
             set(deps, @boss, "nominas", "discoverable")

    assert {:ok, %{visibility: "invisible"}} = set(deps, @boss, "nominas", "invisible")
  end

  test "DS1 who is neither the owner nor an admin gets the same refusal for an area that exists and for one that does not" do
    deps = world()

    assert {:error, {:forbidden, :area_visibility}} = set(deps, @luis, "finanzas", "discoverable")
    assert {:error, {:forbidden, :area_visibility}} = set(deps, @luis, "nominas", "discoverable")
    assert {:error, {:forbidden, :area_visibility}} = set(deps, @luis, "ghost", "discoverable")
  end

  test "DS1 only the admin of the network is told that an area does not exist" do
    deps = world()

    assert {:error, {:not_found, :area, "ghost"}} = set(deps, @ana, "ghost", "open")
  end

  test "DS1 the change is kept in the history with who, why and what changed" do
    deps = world()

    assert {:ok, _} =
             UpdateAreaVisibility.run(
               %{
                 actor: @boss,
                 network: "estudio",
                 area_id: "finanzas",
                 visibility: "discoverable",
                 reason: "The team must know it exists"
               },
               deps
             )

    assert [entry] = deps.roles.history("estudio", "role:boss", 10)
    assert entry.action == "area_visibility"
    assert entry.actor_id == "boss"
    assert entry.reason == "The team must know it exists"

    assert entry.changes == %{
             "visibility" => [%{"area" => "finanzas", "visibility" => "discoverable"}]
           }

    # setting the same level again writes nothing
    assert {:ok, _} = set(deps, @boss, "finanzas", "discoverable")
    assert [_one] = deps.roles.history("estudio", "role:boss", 10)
  end
end
