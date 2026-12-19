defmodule Tejente.Knowledge.EntityStoreTest do
  @moduledoc "EN2, EN4, EN1 (plan 2026-12-17-entities): entities and types in PostgreSQL, whole, one network apart from another."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityTombstone, EntityType}
  alias Tejente.Knowledge.Entities.Infrastructure.EctoEntityStore, as: Store
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork, as: Uow
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    :ok
  end

  @at ~U[2026-12-17 10:00:00Z]

  defp entity(id, area, type, name, extra \\ %{}) do
    {:ok, e} =
      Entity.create(
        Map.merge(
          %{id: id, area: area, type: type, kind: :generic, name: name, author: "ana", at: @at},
          extra
        )
      )

    e
  end

  defp type(area, name, kind \\ :generic) do
    {:ok, t} = EntityType.declare(%{area: area, name: name, kind: kind, by: "ana", at: @at})
    t
  end

  test "EN2 an entity comes back whole: aliases, history, dates and atoms" do
    acme = Scope.new("acme")

    e =
      entity("entity_1", "projects", "cliente", "Benimaclet", %{
        aliases: ["Res. Benimaclet"],
        external_id: "CLI-1",
        reason: "alta"
      })

    Uow.in_area(acme, "projects", &Store.save(&1, e))
    assert ^e = Store.get(acme, "entity_1")
    assert Store.get(acme, "entity_missing") == nil

    {:ok, {edited, _}} = Entity.edit(e, %{name: "Benimaclet II"}, %{by: "pedro", at: @at})
    Uow.in_area(acme, "projects", &Store.save(&1, edited))
    assert ^edited = Store.get(acme, "entity_1")
  end

  test "EN4 an external identifier is unique per area and type, and free in another" do
    acme = Scope.new("acme")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save(tx, entity("entity_1", "projects", "cliente", "A", %{external_id: "CLI-1"}))
      Store.save(tx, entity("entity_2", "projects", "proyecto", "B", %{external_id: "CLI-1"}))
      # without identifier, as many as you like
      Store.save(tx, entity("entity_3", "projects", "cliente", "C"))
      Store.save(tx, entity("entity_4", "projects", "cliente", "D"))
    end)

    Uow.in_area(
      acme,
      "regulations",
      &Store.save(&1, entity("entity_5", "regulations", "cliente", "E", %{external_id: "CLI-1"}))
    )

    assert_raise Postgrex.Error, fn ->
      Uow.in_area(
        acme,
        "projects",
        &Store.save(&1, entity("entity_6", "projects", "cliente", "F", %{external_id: "CLI-1"}))
      )
    end

    assert %{id: "entity_1"} = Store.find_by_external_id(acme, "projects", "cliente", "CLI-1")
    assert %{id: "entity_5"} = Store.find_by_external_id(acme, "regulations", "cliente", "CLI-1")
    assert Store.find_by_external_id(acme, "projects", "cliente", "CLI-9") == nil
  end

  test "EN8 entities are listed in creation order, by area and type, and counted by type" do
    acme = Scope.new("acme")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save(tx, entity("entity_1", "projects", "cliente", "A"))
      Store.save(tx, entity("entity_2", "projects", "proyecto", "B"))
      Store.save(tx, entity("entity_3", "regulations", "cliente", "C"))
    end)

    assert ["entity_1", "entity_2", "entity_3"] = acme |> Store.list(%{}) |> Enum.map(& &1.id)

    assert ["entity_1", "entity_2"] =
             acme |> Store.list(%{areas: ["projects"]}) |> Enum.map(& &1.id)

    assert ["entity_1", "entity_3"] =
             acme |> Store.list(%{type: "cliente"}) |> Enum.map(& &1.id)

    assert [] = Store.list(acme, %{areas: []})
    assert Store.count_of_type(acme, "projects", "cliente") == 1
    assert Store.count_of_type(acme, "projects", "otro") == 0
  end

  test "EN1 a type is found ignoring case and accents, listed by area, and removed" do
    acme = Scope.new("acme")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save_type(tx, type("projects", "Cliente"))
      Store.save_type(tx, type("projects", "sistema", :system))
      Store.save_type(tx, type("regulations", "Cliente"))
    end)

    assert %{name: "Cliente", kind: :generic} = Store.get_type(acme, "projects", " cliénte ")
    assert Store.get_type(acme, "projects", "otro") == nil

    assert ["Cliente", "sistema", "Cliente"] =
             acme |> Store.list_types(%{}) |> Enum.map(& &1.name)

    assert ["Cliente"] =
             acme |> Store.list_types(%{areas: ["regulations"]}) |> Enum.map(& &1.name)

    Uow.in_area(acme, "projects", &Store.delete_type(&1, "projects", "CLIENTE"))
    assert Store.get_type(acme, "projects", "Cliente") == nil
    assert %{} = Store.get_type(acme, "regulations", "Cliente")
  end

  test "EN2 another network never sees them" do
    Uow.in_area(Scope.new("acme"), "projects", fn tx ->
      Store.save(tx, entity("entity_1", "projects", "cliente", "A", %{external_id: "X"}))
      Store.save_type(tx, type("projects", "cliente"))
    end)

    globex = Scope.new("globex")
    assert Store.get(globex, "entity_1") == nil
    assert Store.find_by_external_id(globex, "projects", "cliente", "X") == nil
    assert Store.list(globex, %{}) == []
    assert Store.list_types(globex, %{}) == []
    assert Store.get_type(globex, "projects", "cliente") == nil
    assert Store.count_of_type(globex, "projects", "cliente") == 0
  end

  test "EN13 links are added once, listed in order, removed, and another network never sees them" do
    acme = Scope.new("acme")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save(tx, entity("entity_1", "projects", "cliente", "A"))
      assert Store.add_link(tx, "entity_1", :claim, "claim_1") == :added
      assert Store.add_link(tx, "entity_1", :work, "work_1") == :added
      assert Store.add_link(tx, "entity_1", :claim, "claim_1") == :exists
      assert Store.add_link(tx, "entity_1", :gap, "gap_1") == :added
    end)

    assert [
             %{type: :claim, target_id: "claim_1"},
             %{type: :work, target_id: "work_1"},
             %{type: :gap, target_id: "gap_1"}
           ] = Store.links(acme, "entity_1")

    assert Store.links(Scope.new("globex"), "entity_1") == []

    Uow.in_area(acme, "projects", fn tx ->
      assert Store.remove_link(tx, "entity_1", :work, "work_1") == :removed
      assert Store.remove_link(tx, "entity_1", :work, "work_1") == :missing
    end)

    assert [%{type: :claim}, %{type: :gap}] = Store.links(acme, "entity_1")
    Uow.in_area(acme, "projects", &Store.remove_links(&1, "entity_1"))
    assert Store.links(acme, "entity_1") == []
  end

  test "EN18 entities are found by the folded names they are called by, and a merged one by none" do
    acme = Scope.new("acme")

    a =
      entity("entity_1", "projects", "cliente", "Hospital La Fé", %{
        aliases: ["H. La Fe"],
        external_id: "CLI-0042"
      })

    b = entity("entity_2", "projects", "cliente", "Otro")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save(tx, a)
      Store.save(tx, b)
    end)

    assert ["entity_1"] = acme |> Store.find_by_names(["hospital la fe"]) |> Enum.map(& &1.id)

    assert ["entity_1"] =
             acme |> Store.find_by_names(["h la fe", "cli 0042"]) |> Enum.map(& &1.id)

    assert ["entity_1", "entity_2"] =
             acme |> Store.find_by_names(["otro", "cli 0042"]) |> Enum.map(& &1.id)

    assert Store.find_by_names(acme, ["nobody"]) == []
    assert Store.find_by_names(acme, []) == []
    assert Store.find_by_names(Scope.new("globex"), ["otro"]) == []

    # a rename drops the old names; a merge drops them all
    {:ok, {renamed, _}} = Entity.edit(a, %{name: "Nuevo nombre"}, %{by: "pedro", at: @at})
    Uow.in_area(acme, "projects", &Store.save(&1, renamed))
    assert Store.find_by_names(acme, ["hospital la fe"]) == []
    assert ["entity_1"] = acme |> Store.find_by_names(["nuevo nombre"]) |> Enum.map(& &1.id)

    {:ok, {_, absorbed}} =
      Entity.merge(b, renamed, %{by: "marta", at: @at, reason: "same"})

    Uow.in_area(acme, "projects", &Store.save(&1, absorbed))
    assert Store.find_by_names(acme, ["nuevo nombre", "h la fe", "cli 0042"]) == []
    assert %{merged_into: "entity_2"} = Store.get(acme, "entity_1")
  end

  test "EN20 an entity is deleted with its names, the entities of a target are found, and the catalog counts" do
    acme = Scope.new("acme")
    a = entity("entity_1", "projects", "cliente", "Hospital La Fe", %{aliases: ["H La Fe"]})
    b = entity("entity_2", "projects", "cliente", "Otro")
    c = entity("entity_3", "building", "obra", "Torre")
    {:ok, {survivor, merged}} = Entity.merge(b, a, %{by: "marta", at: @at, reason: "same"})

    Uow.in_areas(acme, ["building", "projects"], fn tx ->
      for e <- [merged, survivor, c], do: Store.save(tx, e)
      Store.add_link(tx, "entity_1", :claim, "claim_1")
      Store.add_link(tx, "entity_3", :claim, "claim_1")
    end)

    assert ["entity_1", "entity_3"] = Store.entities_of(acme, :claim, "claim_1")
    assert Store.entities_of(acme, :work, "claim_1") == []

    assert [
             %{area: "building", type: "obra", count: 1},
             %{area: "projects", type: "cliente", count: 1}
           ] =
             Store.counts(acme, nil)

    assert [%{area: "building"}] = Store.counts(acme, ["building"])
    assert Store.counts(Scope.new("globex"), nil) == []

    Uow.in_area(acme, "projects", &Store.delete(&1, "entity_1"))
    assert Store.get(acme, "entity_1") == nil
    assert ["entity_2"] = acme |> Store.find_by_names(["hospital la fe"]) |> Enum.map(& &1.id)

    Uow.in_area(acme, "projects", &Store.delete(&1, "entity_2"))
    assert Store.find_by_names(acme, ["hospital la fe"]) == []
  end

  test "EN23 a tombstone is stored once, as it was, per network and area" do
    acme = Scope.new("acme")

    tombstone =
      EntityTombstone.build(entity("entity_1", "projects", "cliente", "X"), %{
        by: "marta",
        at: @at,
        reason: "request",
        deleted: %{claims: 2},
        unlinked: %{works: 1}
      })

    Uow.in_area(acme, "projects", &Store.save_tombstone(&1, tombstone))
    Uow.in_area(acme, "projects", &Store.save_tombstone(&1, %{tombstone | reason: "changed"}))

    assert ^tombstone = Store.get_tombstone(acme, "entity_1")
    assert [^tombstone] = Store.list_tombstones(acme, nil)
    assert [^tombstone] = Store.list_tombstones(acme, ["projects"])
    assert Store.list_tombstones(acme, ["building"]) == []
    assert Store.get_tombstone(Scope.new("globex"), "entity_1") == nil
  end
end
