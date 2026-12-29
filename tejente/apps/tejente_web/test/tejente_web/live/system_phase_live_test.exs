defmodule TejenteWeb.SystemPhaseLiveTest do
  # XP2 (SPRINT-150, ADR-143): the pages and pictures name the external system that has a phase.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Cases.Application.{Get, Start}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Infrastructure.Stores
  alias Tejente.Knowledge.Work.Application.Close
  alias Tejente.Knowledge.Workflows.Application.Get, as: GetWorkflow
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias TejenteWeb.Diagrams.{CaseSheet, WorkflowSheet}
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @areas [%{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}]
  @opts %{names: %{}, date: ~D[2026-12-20], max_lines: nil}

  setup %{conn: conn} do
    network = McpHelpers.create_network("estudio", @areas)
    {conn, user} = AuthHelpers.log_in(conn)
    McpHelpers.add_member(network, user, "marta", ["role:partner"])
    register!(network, "extsys_a", "Builder")

    phase = &%{name: &1, responsible: &2, closes: "c", work_title: "#{&1} {case}"}

    {:ok, created} =
      Propose.run(deps(), "marta", %{
        request_id: req(),
        area: "projects",
        name: "Delivery",
        phases: [
          Map.put(phase.("draft", %{person: "marta"}), :next, "build"),
          phase.("build", %{system: "extsys_a"})
        ]
      })

    {:ok, _} =
      Decide.run(deps(), "marta", %{
        request_id: req(),
        ids: [created.version_id],
        action: :approve
      })

    {:ok, started} =
      Start.run(deps(), "marta", %{request_id: req(), area: "projects", name: "Acme"})

    cmd = %{request_id: req(), id: started.work_id, outcome: :done, reason: "Ready."}
    {:ok, %{case: %{next_work_id: work_id}}} = Close.run(deps(), "marta", cmd)

    %{conn: conn, case_id: started.case_id, work_id: work_id, workflow_id: created.workflow_id}
  end

  defp deps, do: WebHelpers.deps("estudio")
  defp req, do: "r-#{System.unique_integer([:positive])}"

  defp register!(network, id, name) do
    system = %ExternalSystem{
      id: id,
      name: name,
      created_by: "marta",
      created_at: DateTime.utc_now(),
      confirmed: %Endpoint{
        url: "https://#{id}.example.com/hook",
        secret: "whsec_" <> Base.encode64(String.duplicate("k", 32)),
        areas: :all
      }
    }

    store = Stores.postgres().external_systems
    scope = TejenteWeb.Composition.scheduled_deps(network).scope
    Stores.postgres().uow.in_areas(scope, [], &store.insert(&1, system))
  end

  test "XP2 the page of the work says the system has it", %{conn: conn, work_id: id} do
    {:ok, _, html} = live(conn, "/n/estudio/work/#{id}")
    assert html =~ "Builder"
    refute html =~ "extsys_a"

    {:ok, _, list} = live(conn, "/n/estudio/work")
    assert list =~ "Builder"
  end

  test "XP2 the page of the case names it", %{conn: conn, case_id: id} do
    {:ok, _, html} = live(conn, "/n/estudio/cases/#{id}")
    assert html =~ "Builder"

    {:ok, view, _} = live(conn, "/n/estudio/cases")
    assert view |> element("[data-waits]") |> render() =~ "Builder"
  end

  test "XP2 the pictures of the workflow and of the case name it",
       %{workflow_id: workflow_id, case_id: case_id} do
    {:ok, workflow} = GetWorkflow.run(deps(), "marta", %{id: workflow_id})
    assert words(WorkflowSheet.svg(workflow, @opts)) =~ "Responsible: Builder"

    {:ok, found} = Get.run(deps(), "marta", %{id: case_id, with_diagram: true})
    text = words(CaseSheet.svg(found, @opts))
    assert text =~ "Responsible: Builder"
    refute text =~ "extsys_a"
  end

  defp words(%{svg: svg}),
    do: svg |> String.replace(~r/<[^>]*>/, " ") |> String.replace(~r/\s+/, " ")
end
