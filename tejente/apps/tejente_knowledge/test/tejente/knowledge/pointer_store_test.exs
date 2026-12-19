defmodule Tejente.Knowledge.PointerStoreTest do
  @moduledoc "PT16 (ADR-061): pointers and their revisions in PostgreSQL, whole, one network apart from another."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerRevision}
  alias Tejente.Knowledge.Pointers.Infrastructure.EctoPointerStore, as: Store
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

  defp pointer(id, area, extra \\ %{}) do
    {:ok, p} =
      Pointer.propose(
        Map.merge(
          %{
            id: id,
            area: area,
            name: "ERP clients",
            description: "Billing data",
            destination: "entity_erp",
            by: "marta",
            at: @at
          },
          extra
        )
      )

    p
  end

  defp revision(id, pointer_id, area, fields \\ %{}) do
    {:ok, r} =
      PointerRevision.propose(
        Map.merge(
          %{
            id: id,
            pointer_id: pointer_id,
            area: area,
            by: "marta",
            at: @at,
            mcp: %{name: "erp-mcp", source: "catalog"},
            tool: "get_client",
            params: %{"customer" => "{externalId}"},
            skill: %{area: area, name: "erp-lookup"},
            contact: "ana@example.com"
          },
          fields
        ),
        :system
      )

    r
  end

  test "PT16 a pointer comes back whole, with its history; saving again replaces it" do
    acme = Scope.new("acme")
    p = pointer("pointer_1", "projects")
    Uow.in_area(acme, "projects", &Store.save(&1, p))
    assert ^p = Store.get(acme, "pointer_1")
    assert Store.get(acme, "pointer_missing") == nil

    {:ok, approved} = Pointer.approve(p, "ana", ~U[2026-12-17 11:00:00Z])
    Uow.in_area(acme, "projects", &Store.save(&1, approved))
    assert ^approved = Store.get(acme, "pointer_1")
  end

  test "PT16 a revision comes back whole: the maps, the skill reference and the contact" do
    acme = Scope.new("acme")
    r = revision("ptrr_1", "pointer_1", "projects")
    Uow.in_area(acme, "projects", &Store.save_revision(&1, r))

    assert ^r = Store.get_revision(acme, "ptrr_1")

    assert %{skill: %{channel: :stable}, params: %{"customer" => _}, contact: "ana@example.com"} =
             r

    assert Store.get_revision(acme, "ptrr_missing") == nil
  end

  test "PT16 pointers are listed in creation order, by area and by state" do
    acme = Scope.new("acme")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save(tx, pointer("pointer_1", "projects"))
      Store.save(tx, pointer("pointer_2", "projects"))
      Store.save(tx, pointer("pointer_3", "regulations"))
    end)

    {:ok, approved} = Pointer.approve(pointer("pointer_2", "projects"), "ana", @at)
    Uow.in_area(acme, "projects", &Store.save(&1, approved))

    assert ["pointer_1", "pointer_2", "pointer_3"] = acme |> Store.list(%{}) |> Enum.map(& &1.id)

    assert ["pointer_1", "pointer_3"] =
             acme |> Store.list(%{states: [:proposed]}) |> Enum.map(& &1.id)

    assert ["pointer_2"] =
             acme
             |> Store.list(%{areas: ["projects"], states: [:active]})
             |> Enum.map(& &1.id)

    assert [] = Store.list(acme, %{areas: []})
  end

  test "PT16 revisions are listed by pointer in creation order, and by area and state" do
    acme = Scope.new("acme")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save_revision(tx, revision("ptrr_1", "pointer_1", "projects"))
      Store.save_revision(tx, revision("ptrr_2", "pointer_1", "projects"))
      Store.save_revision(tx, revision("ptrr_3", "pointer_2", "regulations"))
    end)

    {:ok, approved} =
      PointerRevision.approve(revision("ptrr_1", "pointer_1", "projects"), "m", @at)

    Uow.in_area(acme, "projects", &Store.save_revision(&1, approved))

    assert ["ptrr_1", "ptrr_2"] = acme |> Store.revisions("pointer_1") |> Enum.map(& &1.id)

    assert ["ptrr_2", "ptrr_3"] =
             acme |> Store.list_revisions(%{states: [:pending]}) |> Enum.map(& &1.id)

    assert ["ptrr_2"] =
             acme
             |> Store.list_revisions(%{areas: ["projects"], states: [:pending]})
             |> Enum.map(& &1.id)
  end

  test "PT16 another network never sees them" do
    Uow.in_area(Scope.new("acme"), "projects", fn tx ->
      Store.save(tx, pointer("pointer_1", "projects"))
      Store.save_revision(tx, revision("ptrr_1", "pointer_1", "projects"))
    end)

    globex = Scope.new("globex")
    assert Store.get(globex, "pointer_1") == nil
    assert Store.get_revision(globex, "ptrr_1") == nil
    assert Store.list(globex, %{}) == []
    assert Store.revisions(globex, "pointer_1") == []
    assert Store.list_revisions(globex, %{}) == []
  end
end
