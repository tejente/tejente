defmodule Tejente.Networks.FirstAreaTest do
  # ON41: the area a network is born with when whoever creates it asks for one.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Networks.Application.{ChangeRegistration, CreateNetwork, OpenNetwork}
  alias Tejente.Networks.Settings.Domain.Settings
  alias Tejente.Networks.Test.Deps
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.registration.manage networks.network.create))
  @description "Criteria with no area of their own yet."
  @general %{
    "id" => "general",
    "owner" => "role:admin",
    "description" => @description,
    "policy" => %{}
  }

  defp create(deps, extra) do
    input = Map.merge(%{actor: @instance, id: "estudio", name: "Estudio"}, extra)
    CreateNetwork.run(input, deps)
  end

  defp open(deps, extra) do
    {:ok, _} = ChangeRegistration.run(%{actor: @instance, open: true}, deps)

    input = %{
      actor: Actor.user("u-ana", []),
      id: "estudio",
      name: "Estudio",
      actor_id: "ana",
      member_name: "Ana",
      secret: "sk-or-v1-0123456789abcdef-wxyz",
      test: fn _ -> :ok end
    }

    OpenNetwork.run(Map.merge(input, extra), deps)
  end

  defp areas(deps), do: deps.settings.search("estudio").areas

  test "ON41 the first area is added only to settings with no area, when it is asked for" do
    empty = Settings.new("estudio", %{})
    own = Settings.new("estudio", %{areas: [%{"id" => "projects", "owner" => "role:partner"}]})

    assert Settings.with_first_area(empty, @description).areas == [@general]
    assert Settings.with_first_area(empty, nil) == empty
    assert Settings.with_first_area(own, @description) == own
  end

  test "ON41 CreateNetwork stores the area, with its role in the catalog" do
    deps = Deps.networks()
    {:ok, _} = create(deps, %{first_area: @description})

    assert areas(deps) == [@general]
    assert deps.roles.get("estudio", "role:admin")
  end

  test "ON41 CreateNetwork without the input, or with areas of its own, stores what it did" do
    deps = Deps.networks()
    {:ok, _} = create(deps, %{})
    assert areas(deps) == []

    own = %{"id" => "projects", "owner" => "role:partner"}
    extra = %{id: "taller", settings: %{areas: [own]}, first_area: @description}
    {:ok, _} = create(deps, extra)
    assert deps.settings.search("taller").areas == [own]
  end

  test "ON41 OpenNetwork stores the area with the input and none without it" do
    deps = Deps.networks()
    {:ok, _} = open(deps, %{first_area: @description})
    assert areas(deps) == [@general]
    assert deps.roles.get("estudio", "role:admin")
  end

  test "ON41 OpenNetwork without the input stores no area" do
    deps = Deps.networks()
    {:ok, _} = open(deps, %{})
    assert areas(deps) == []
  end
end
