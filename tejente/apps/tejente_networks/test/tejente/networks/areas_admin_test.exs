defmodule Tejente.Networks.AreasAdminTest do
  # AR2, AR3, AR7: the network admin creates and edits areas.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Settings.Application.{CreateArea, UpdateArea}
  alias Tejente.Networks.Test.{AreaValidator, Catalog, Deps}
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @ana Actor.user("u-ana", [])
  @areas [
    %{"id" => "building", "owner" => "role:site-manager", "policy" => %{"level" => "reviewed"}}
  ]

  defp world do
    deps = Deps.networks()

    {:ok, _} =
      CreateNetwork.run(
        %{actor: @instance, id: "estudio", name: "Estudio", settings: %{areas: @areas}},
        deps
      )

    Catalog.seed(deps, "estudio", ~w(role:partner role:other role:a))

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "estudio",
          user_id: "u-ana",
          actor_id: "ana",
          kind: :person,
          roles: [],
          admin: true
        },
        deps
      )

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "estudio",
          user_id: "u-luis",
          actor_id: "luis",
          kind: :person,
          roles: []
        },
        deps
      )

    deps
  end

  defp create(deps, area, extra \\ %{}),
    do: CreateArea.run(Map.merge(%{actor: @ana, network: "estudio", area: area}, extra), deps)

  test "AR2 an admin creates an area and a sub-area; the settings version goes up" do
    deps = world()

    assert {:ok, %{version: 1, area_id: "roofs"}} =
             create(deps, %{
               "id" => "roofs",
               "parent" => "building",
               "owner" => "role:site-manager"
             })

    assert {:ok, %{version: 2, areas: areas}} =
             create(deps, %{
               "id" => "projects",
               "owner" => "role:partner",
               "policy" => %{"level" => "open"}
             })

    assert Enum.map(areas, & &1["id"]) == ["building", "roofs", "projects"]
    assert %{version: 2} = deps.settings.search("estudio")
  end

  test "AR2 only an admin of that network; AreaTree rules and the core's validator are enforced" do
    deps = world()
    area = %{"id" => "roofs", "owner" => "role:site-manager"}

    assert {:error, {:forbidden, :network_admin}} =
             create(deps, area, %{actor: Actor.user("u-luis", [])})

    assert {:error, {:forbidden, :network_admin}} = create(deps, area, %{actor: @instance})
    assert {:error, :parent_not_found} = create(deps, Map.put(area, "parent", "nope"))
    assert {:error, :duplicate_id} = create(deps, %{area | "id" => "building"})

    AreaValidator.reject_areas(["area \"roofs\": level must be open, reviewed or protected"])
    assert {:error, {:invalid_areas, [problem]}} = create(deps, area)
    assert problem =~ "level must be"
    assert %{version: 0, areas: @areas} = deps.settings.search("estudio")
  end

  test "AR2 no new area has an id of more than 200 characters, alone or with its network" do
    deps = world()
    long = String.duplicate("a", 201)

    assert {:error, :id_too_long} = create(deps, %{"id" => long, "owner" => "role:a"})

    assert {:error, :id_too_long} =
             CreateNetwork.run(
               %{
                 actor: @instance,
                 id: "otra",
                 name: "Otra",
                 settings: %{areas: [%{"id" => long, "owner" => "role:a"}]}
               },
               deps
             )

    assert deps.settings.search("otra") == nil
  end

  test "AR2 a reserved id cannot be created again" do
    deps = world()
    settings = deps.settings.search("estudio")
    :ok = deps.settings.update_if_version(%{settings | retired_area_ids: ["old"]}, 0)
    assert {:error, :reserved_id} = create(deps, %{"id" => "old", "owner" => "role:a"})
  end

  test "AR3 an admin changes owner and policy; id, parent and status cannot be changed" do
    deps = world()

    update = fn changes, extra ->
      UpdateArea.run(
        Map.merge(
          %{actor: @ana, network: "estudio", area_id: "building", changes: changes},
          extra
        ),
        deps
      )
    end

    assert {:ok, %{areas: [%{"owner" => "role:partner", "policy" => %{"level" => "protected"}}]}} =
             update.(%{"owner" => "role:partner", "policy" => %{"level" => "protected"}}, %{})

    assert {:error, :immutable_field} = update.(%{"id" => "x"}, %{})
    assert {:error, :immutable_field} = update.(%{"status" => "retiring"}, %{})

    assert {:error, :not_found} =
             UpdateArea.run(
               %{
                 actor: @ana,
                 network: "estudio",
                 area_id: "nope",
                 changes: %{"owner" => "role:a"}
               },
               deps
             )
  end

  test "AR7 a write made from a stale screen loses cleanly" do
    deps = world()
    change = %{"owner" => "role:partner"}

    assert {:ok, %{version: 1}} =
             UpdateArea.run(
               %{
                 actor: @ana,
                 network: "estudio",
                 area_id: "building",
                 changes: change,
                 version: 0
               },
               deps
             )

    assert {:error, :stale_settings} =
             UpdateArea.run(
               %{
                 actor: @ana,
                 network: "estudio",
                 area_id: "building",
                 changes: %{"owner" => "role:other"},
                 version: 0
               },
               deps
             )

    assert {:ok, %{version: 2}} =
             UpdateArea.run(
               %{
                 actor: @ana,
                 network: "estudio",
                 area_id: "building",
                 changes: %{"owner" => "role:other"},
                 version: 1
               },
               deps
             )

    assert %{areas: [%{"owner" => "role:other"}]} = deps.settings.search("estudio")
  end
end
