defmodule Tejente.Networks.AreaRetirementTest do
  # AR4, AR5, AR6: retiring an area asks the core; the answer removes it (id reserved) or reopens it.
  use ExUnit.Case, async: true

  alias Tejente.EventBus.InMemory
  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Networks.Networks.Application.CreateNetwork

  alias Tejente.Networks.Settings.Application.{
    AnswerAreaRetirement,
    AreaOpenNow,
    CreateArea,
    RequestAreaRetirement
  }

  alias Tejente.Networks.Test.Deps
  alias Tejente.NetworksContracts.AreaRetirementRequested
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @ana Actor.user("u-ana", [])
  @areas [
    %{"id" => "building", "owner" => "role:site-manager"},
    %{"id" => "roofs", "parent" => "building", "owner" => "role:site-manager"}
  ]

  defp world do
    deps = Deps.networks()

    {:ok, _} =
      CreateNetwork.run(
        %{actor: @instance, id: "estudio", name: "Estudio", settings: %{areas: @areas}},
        deps
      )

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

    deps
  end

  defp request(deps, area, actor \\ @ana),
    do: RequestAreaRetirement.run(%{actor: actor, network: "estudio", area_id: area}, deps)

  defp requests, do: Enum.filter(InMemory.published(), &match?(%AreaRetirementRequested{}, &1))

  defp area(deps, id), do: deps.settings.search("estudio").areas |> Enum.find(&(&1["id"] == id))

  test "AR4 asking marks the area as retiring and publishes the request, ids only" do
    deps = world()
    assert {:ok, %{status: :retiring}} = request(deps, "roofs")
    assert %{"status" => "retiring"} = area(deps, "roofs")

    assert [%AreaRetirementRequested{network_id: "estudio", area_id: "roofs", actor_id: "ana"}] =
             requests()
  end

  test "FM76 an area takes writes until it is being retired, read from the settings of now" do
    deps = world()
    assert AreaOpenNow.run("estudio", "roofs", deps)
    {:ok, _} = request(deps, "roofs")
    refute AreaOpenNow.run("estudio", "roofs", deps)
    assert AreaOpenNow.run("estudio", "building", deps)
    refute AreaOpenNow.run("estudio", "nope", deps)
    refute AreaOpenNow.run("other", "roofs", deps)
  end

  test "AR4 only an admin asks, an area with sub-areas cannot be retired, and an unknown area is refused" do
    deps = world()
    assert {:error, {:forbidden, :network_admin}} = request(deps, "roofs", Actor.user("u-x", []))
    assert {:error, :has_children} = request(deps, "building")
    assert {:error, :not_found} = request(deps, "nope")
    assert requests() == []
  end

  test "AR5 asking again for a retiring area publishes the request again (retry) without changing anything" do
    deps = world()
    {:ok, _} = request(deps, "roofs")
    version = deps.settings.search("estudio").version
    assert {:ok, %{status: :retiring}} = request(deps, "roofs")
    assert deps.settings.search("estudio").version == version
    assert length(requests()) == 2
  end

  test "AR4 the core's confirmation removes the area and reserves its id; repeating it changes nothing" do
    deps = world()
    {:ok, _} = request(deps, "roofs")

    assert :ok = AnswerAreaRetirement.confirmed("estudio", "roofs", deps)
    settings = deps.settings.search("estudio")
    assert Enum.map(settings.areas, & &1["id"]) == ["building"]
    assert settings.retired_area_ids == ["roofs"]

    assert :ok = AnswerAreaRetirement.confirmed("estudio", "roofs", deps)
    assert deps.settings.search("estudio").retired_area_ids == ["roofs"]

    assert {:error, :reserved_id} =
             CreateArea.run(
               %{actor: @ana, network: "estudio", area: %{"id" => "roofs", "owner" => "role:a"}},
               deps
             )
  end

  test "AR6 the core's rejection reopens the area with what blocked it, and a new request clears it" do
    deps = world()
    {:ok, _} = request(deps, "roofs")
    counts = %{"claims" => 7, "proposals" => 2, "gaps" => 1, "disputes" => 0, "imports" => 0}

    assert :ok = AnswerAreaRetirement.rejected("estudio", "roofs", counts, deps)
    assert %{"retirementRejection" => ^counts} = area = area(deps, "roofs")
    refute Map.has_key?(area, "status")

    assert :ok = AnswerAreaRetirement.rejected("estudio", "roofs", counts, deps)
    {:ok, _} = request(deps, "roofs")
    refute Map.has_key?(area(deps, "roofs"), "retirementRejection")
  end

  test "AR4 an answer for an area that is not retiring is ignored" do
    deps = world()
    assert :ok = AnswerAreaRetirement.confirmed("estudio", "roofs", deps)
    assert Enum.map(deps.settings.search("estudio").areas, & &1["id"]) == ["building", "roofs"]
    assert deps.settings.search("estudio").retired_area_ids == []
  end
end
