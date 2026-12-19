defmodule Tejente.Knowledge.WorkStoreTest do
  @moduledoc "WK1, WK5 (request 17): work in PostgreSQL, its history intact, one network apart from another."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork, as: Uow
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Work.Infrastructure.EctoWorkStore, as: Store

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    :ok
  end

  defp work(id, area, overrides \\ %{}) do
    Work.create(
      Map.merge(
        %{
          id: id,
          area: area,
          title: "Revisar #{id}",
          author: "pedro",
          assignees: ["ana"],
          links: [%{type: :claim, id: "claim_1"}],
          priority: :high,
          due_at: ~U[2026-12-30 10:00:00Z],
          at: ~U[2026-12-15 10:00:00Z]
        },
        overrides
      )
    )
  end

  test "WK1 a work comes back whole: dates, atoms, assignees, links and history" do
    acme = Scope.new("acme")

    {:ok, started} =
      Work.move(work("work_1", "projects"), :in_progress, "ana", ~U[2026-12-16 09:00:00Z], nil)

    Uow.in_area(acme, "projects", &Store.save(&1, started))

    assert ^started = Store.get(acme, "work_1")
    assert Store.get(acme, "work_missing") == nil
  end

  test "WK1 saving again replaces; list filters by area and state in creation order" do
    acme = Scope.new("acme")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save(tx, work("work_1", "projects"))
      Store.save(tx, work("work_2", "projects"))
      Store.save(tx, work("work_3", "regulations"))
    end)

    {:ok, closed} =
      Work.close(work("work_2", "projects"), :done, "Hecho", "pedro", ~U[2026-12-17 09:00:00Z])

    Uow.in_area(acme, "projects", &Store.save(&1, closed))

    assert ["work_1", "work_2", "work_3"] = acme |> Store.list(%{}) |> Enum.map(& &1.id)
    assert ["work_1", "work_2"] = acme |> Store.list(%{areas: ["projects"]}) |> Enum.map(& &1.id)
    assert ["work_1", "work_3"] = acme |> Store.list(%{states: [:open]}) |> Enum.map(& &1.id)

    assert ["work_2"] =
             acme |> Store.list(%{areas: ["projects"], states: [:done]}) |> Enum.map(& &1.id)
  end

  test "WK5 another network never sees it" do
    Uow.in_area(Scope.new("acme"), "projects", &Store.save(&1, work("work_1", "projects")))
    assert Store.get(Scope.new("globex"), "work_1") == nil
    assert Store.list(Scope.new("globex"), %{}) == []
  end
end
