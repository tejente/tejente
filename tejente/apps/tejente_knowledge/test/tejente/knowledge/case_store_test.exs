defmodule Tejente.Knowledge.CaseStoreTest do
  @moduledoc "WF13, WF23 (ADR-081): cases and the link of a work to its case in PostgreSQL."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Cases.Infrastructure.EctoCaseStore, as: Store
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork, as: Uow
  alias Tejente.Knowledge.Shared.Infrastructure.Sql
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Work.Infrastructure.EctoWorkStore, as: Works

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    :ok
  end

  @at ~U[2026-12-19 10:00:00Z]

  defp a_case(id) do
    %{
      id: id,
      area: "sales",
      workflow_id: "workflow_1",
      version_id: "wfv_1",
      version: 1,
      name: "Acme",
      author: "marta",
      at: @at
    }
    |> Case.start()
    |> Case.open_step("Draft", "work_1", "marta", @at)
  end

  defp work(id, fields),
    do:
      Work.create(
        Map.merge(%{id: id, area: "sales", title: "Draft", author: "marta", at: @at}, fields)
      )

  defp write(scope, fun), do: Uow.in_areas(scope, ["sales"], fun)

  test "WF23 a case comes back whole, only to its network" do
    acme = Scope.new("acme")
    c = a_case("case_1")
    :ok = write(acme, &Store.save(&1, c))

    assert Store.get(acme, "case_1") == c
    assert Store.list(acme, %{areas: ["sales"], states: [:open]}) == [c]
    assert Store.list(acme, %{areas: ["other"]}) == []
    assert Store.get(Scope.new("globex"), "case_1") == nil
    assert Store.list(Scope.new("globex"), %{}) == []
  end

  test "WF23 the link to the case is kept beside the work, not inside it" do
    acme = Scope.new("acme")

    phase_work =
      work("work_1", %{case_id: "case_1", phase: "Draft", visit: 1, role: "role:lead"})

    :ok = write(acme, &Works.save(&1, phase_work))

    assert Works.get(acme, "work_1") == phase_work
    assert [^phase_work] = Works.list(acme, %{})
    assert [^phase_work] = Works.get_many(acme, ["work_1"])

    # what an earlier release reads: `data` alone, with no field it does not know
    [[data]] =
      Sql.rows("SELECT data FROM knowledge.work_items WHERE network_id = $1", ["acme"])

    assert Enum.all?(Work.detached_fields(), &(not is_map_key(data["f"], Atom.to_string(&1))))
  end

  test "WF26 the timing of a phase work comes back beside it" do
    acme = Scope.new("acme")

    timed =
      work("work_1", %{case_id: "case_1", phase: "Draft", visit: 1, expected_time: "P2D"})

    {:ok, taken} = Work.move(timed, :in_progress, "marta", @at, nil)
    told = Work.told_late(taken)
    :ok = write(acme, &Works.save(&1, told))

    found = Works.get(acme, "work_1")
    assert found.expected_time == "P2D"
    assert DateTime.compare(found.expected_at, ~U[2026-12-21 10:00:00Z]) == :eq
    assert DateTime.compare(found.late_at, found.expected_at) == :eq
    refute Work.to_tell_late?(found, ~U[2026-12-30 10:00:00Z])
  end

  test "WF13 the database holds one work per case, phase and visit" do
    acme = Scope.new("acme")
    link = %{case_id: "case_1", phase: "Draft", visit: 1}
    :ok = write(acme, &Works.save(&1, work("work_1", link)))

    assert_raise Postgrex.Error, ~r/work_items_one_per_case_visit/, fn ->
      write(acme, &Works.save(&1, work("work_2", link)))
    end

    :ok = write(acme, &Works.save(&1, work("work_3", %{link | visit: 2})))
    # works of no case are not held to it
    :ok = write(acme, &Works.save(&1, work("work_4", %{})))
    :ok = write(acme, &Works.save(&1, work("work_5", %{})))
  end
end
