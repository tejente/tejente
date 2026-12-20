defmodule Tejente.Knowledge.WorkflowStoreTest do
  @moduledoc "WF10 (ADR-080): workflows and their versions in PostgreSQL, whole, one network apart from another."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork, as: Uow
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Workflows.Domain.{Phase, Workflow, WorkflowVersion}
  alias Tejente.Knowledge.Workflows.Infrastructure.EctoWorkflowStore, as: Store

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    :ok
  end

  @at ~U[2026-12-19 10:00:00Z]

  defp workflow(id, area), do: Workflow.propose(%{id: id, area: area, by: "marta", at: @at})

  defp version(id, workflow_id, number) do
    phase = %Phase{
      name: "Draft",
      responsible: %{agent_of: "marta"},
      closes: "A draft",
      work_title: "Draft {case}",
      branches: [%{answer: "yes"}, %{answer: "no"}]
    }

    {:ok, v} =
      WorkflowVersion.propose(%{
        id: id,
        workflow_id: workflow_id,
        area: "sales",
        number: number,
        name: "Proposals",
        description: nil,
        phases: [phase],
        by: "marta",
        at: @at
      })

    v
  end

  defp write(scope, fun), do: Uow.in_areas(scope, ["sales"], fun)

  test "WF25 the fields of a phase an earlier release does not know are written only when set" do
    acme = Scope.new("acme")
    plain = version("wfv_1", "workflow_1", 1)
    :ok = write(acme, &Store.save_version(&1, plain))
    assert Store.get_version(acme, "wfv_1") == plain

    [[data]] =
      Tejente.Knowledge.Shared.Infrastructure.Sql.rows(
        "SELECT data FROM knowledge.workflow_versions WHERE network_id = $1",
        ["acme"]
      )

    for %{"f" => phase} <- data["f"]["phases"] do
      refute Map.has_key?(phase, "on_overdue")
      refute Map.has_key?(phase, "blocked_handoff")
    end
  end

  test "WF10 a workflow and its versions come back whole, and only to their network" do
    acme = Scope.new("acme")
    w = workflow("workflow_1", "sales")
    {:ok, v1} = WorkflowVersion.approve(version("wfv_1", w.id, 1), "boss", @at)
    v2 = version("wfv_2", w.id, 2)

    write(acme, fn tx ->
      :ok = Store.save(tx, w)
      :ok = Store.save_version(tx, v1)
      :ok = Store.save_version(tx, v2)
    end)

    assert Store.get(acme, w.id) == w
    assert Store.get_version(acme, "wfv_2") == v2
    assert Store.versions(acme, w.id) == [v1, v2]
    assert Store.list(acme, %{areas: ["sales"], states: [:proposed]}) == [w]
    assert Store.list(acme, %{areas: ["other"]}) == []
    assert Store.list_versions(acme, %{states: [:pending]}) == [v2]

    globex = Scope.new("globex")
    assert Store.get(globex, w.id) == nil
    assert Store.get_version(globex, "wfv_1") == nil
    assert Store.list(globex, %{}) == []
  end

  test "WF4 the database holds one open workflow per area and one pending version per workflow" do
    acme = Scope.new("acme")
    w = workflow("workflow_1", "sales")

    write(acme, fn tx ->
      :ok = Store.save(tx, w)
      :ok = Store.save_version(tx, version("wfv_1", w.id, 1))
    end)

    assert_raise Postgrex.Error, ~r/workflows_one_per_area/, fn ->
      write(acme, &Store.save(&1, workflow("workflow_2", "sales")))
    end

    assert_raise Postgrex.Error, ~r/workflow_versions_one_pending/, fn ->
      write(acme, &Store.save_version(&1, version("wfv_2", w.id, 2)))
    end

    # an archived one frees the area
    {:ok, archived} = Workflow.archive(w, "boss", "Old", @at)

    write(acme, fn tx ->
      :ok = Store.save(tx, archived)
      :ok = Store.save(tx, workflow("workflow_2", "sales"))
    end)
  end
end
