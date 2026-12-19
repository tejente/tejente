defmodule Tejente.Knowledge.EntityCatalogTest do
  @moduledoc "EN24 (ADR-060, SPRINT-023): the catalog of entities by area and type, filtered by who asks."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Entities.Application.{Catalog, Create, DeclareType, Delete, Merge}

  # `projects` is seen by everybody; `building-solutions` only by its site manager (ana) and the owner
  defp world do
    areas =
      Enum.map(areas(), fn
        %{id: "building-solutions"} = a ->
          %{a | policy: %{a.policy | default_visibility: "role:site-manager"}}

        a ->
          a
      end)

    w = Tejente.Knowledge.Test.Fixture.setup(areas: areas)
    declare(w, "marta", "projects", "proyecto")
    declare(w, "marta", "projects", "cliente")
    declare(w, "ana", "building-solutions", "cliente")
    w
  end

  defp declare(w, owner, area, name, kind \\ :generic) do
    {:ok, _} =
      DeclareType.run(w.d, owner, %{
        request_id: req(),
        area: area,
        name: name,
        kind: kind,
        description: "d"
      })
  end

  defp create!(w, actor, area, type, name) do
    {:ok, %{entity_id: id}} =
      Create.run(w.d, actor, %{request_id: req(), area: area, type: type, name: name})

    id
  end

  test "EN24 each visible area lists its types with how many entities each has" do
    w = world()
    create!(w, "marta", "projects", "cliente", "Benimaclet")
    create!(w, "marta", "projects", "cliente", "Mislata")
    create!(w, "marta", "projects", "proyecto", "Torre Norte")

    assert {:ok, [%{area: "projects", types: types}]} = Catalog.run(w.d, "pedro")
    assert [%{name: "proyecto", entities: 1}, %{name: "cliente", entities: 2}] = types
    assert Enum.all?(types, &(&1.kind == :generic and &1.description == "d"))
  end

  test "EN24 who does not see the area does not learn that it has clients, not even a zero" do
    w = world()
    create!(w, "ana", "building-solutions", "cliente", "Secret Client")

    assert {:ok, [%{area: "projects"}]} = Catalog.run(w.d, "pedro")

    assert {:ok, [%{area: "building-solutions", types: [%{entities: 1}]}, %{area: "projects"}]} =
             Catalog.run(w.d, "ana")

    refute inspect(Catalog.run(w.d, "pedro")) =~ "Secret"
  end

  test "EN24 naming an area that cannot be seen is the same area_not_found as for a missing one" do
    w = world()

    assert {:error, %{code: :area_not_found}} =
             Catalog.run(w.d, "pedro", %{area: "building-solutions"})

    assert {:error, %{code: :area_not_found}} = Catalog.run(w.d, "pedro", %{area: "nowhere"})

    assert {:ok, [%{area: "building-solutions"}]} =
             Catalog.run(w.d, "ana", %{area: "building-solutions"})
  end

  test "EN24 an area without types is left out, and the redirections and the deleted are not counted" do
    w = world()
    a = create!(w, "marta", "projects", "cliente", "Benimaclet")
    b = create!(w, "marta", "projects", "cliente", "Benimaclet SL")
    c = create!(w, "marta", "projects", "cliente", "Mislata")
    assert {:ok, [%{types: [_, %{entities: 3}]}]} = Catalog.run(w.d, "pedro")

    {:ok, _} = Merge.run(w.d, "marta", %{request_id: req(), from: b, into: a, reason: "same"})
    assert {:ok, [%{types: [_, %{entities: 2}]}]} = Catalog.run(w.d, "pedro")

    {:ok, _} = Delete.run(w.d, "marta", %{request_id: req(), id: c, reason: "request"})
    assert {:ok, [%{types: [_, %{entities: 1}]}]} = Catalog.run(w.d, "pedro")
  end
end
