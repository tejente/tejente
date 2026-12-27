defmodule TejenteWeb.CasesLiveTest do
  # WF32 (ADR-082): the panel of cases, read only, in a network of simulation this test creates.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Cases.Application.{Resume, Start, Upgrade}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Work.Application.{Close, Update}
  alias Tejente.Knowledge.Workflows.Application.{Propose, Revise}
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @areas [
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{
      "id" => "salaries",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  setup %{conn: conn} do
    network = McpHelpers.create_network("estudio", @areas)
    marta = AuthHelpers.create_user()
    McpHelpers.add_member(network, marta, "marta", ["role:partner"])
    {conn, ana} = AuthHelpers.log_in(conn)
    McpHelpers.add_member(network, ana, "ana", ["role:employee"])

    owner =
      Phoenix.ConnTest.init_test_session(Phoenix.ConnTest.build_conn(), %{
        "user_token" => marta.token
      })

    %{conn: conn, owner: owner}
  end

  defp deps, do: WebHelpers.deps("estudio")
  defp req, do: "r-#{System.unique_integer([:positive])}"

  defp phase(name, fields) do
    Map.merge(
      %{name: name, responsible: %{person: "ana"}, closes: "c", work_title: "#{name} {case}"},
      fields
    )
  end

  defp workflow!(area, name, phases) do
    {:ok, created} =
      Propose.run(deps(), "marta", %{request_id: req(), area: area, name: name, phases: phases})

    approve!(created.version_id)
    created
  end

  defp approve!(id) do
    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(deps(), "marta", %{request_id: req(), ids: [id], action: :approve})
  end

  defp start!(area, name) do
    {:ok, started} = Start.run(deps(), "marta", %{request_id: req(), area: area, name: name})
    started
  end

  defp take!(who, id),
    do: {:ok, _} = Update.run(deps(), who, %{request_id: req(), id: id, state: :in_progress})

  defp close!(who, id) do
    {:ok, result} =
      Close.run(deps(), who, %{request_id: req(), id: id, outcome: :done, reason: "Ready."})

    result
  end

  defp offers do
    workflow!("projects", "Offers", [
      phase("Draft", %{next: "Send"}),
      phase("Send", %{
        responsible: %{person: "marta"},
        expected_time: "P0D",
        blocked_exit: "Draft"
      })
    ])
  end

  test "WF32 a late and a blocked case are recognisable and say who they wait for", %{conn: conn} do
    offers()
    late = start!("projects", "Acme")
    %{case: %{next_work_id: send}} = close!("ana", late.work_id)
    take!("marta", send)

    blocked = start!("projects", "Globex")
    take!("ana", blocked.work_id)

    {:ok, _} =
      Update.run(deps(), "ana", %{
        request_id: req(),
        id: blocked.work_id,
        state: :blocked,
        reason: "No data."
      })

    {:ok, view, _} = live(conn, "/n/estudio/cases")

    assert has_element?(view, "#area-projects")
    late_row = ~s([data-case="#{late.case_id}"])
    assert has_element?(view, late_row, "Acme")
    assert has_element?(view, late_row, "Send")
    assert has_element?(view, late_row <> " [data-mark=late]")
    assert has_element?(view, late_row <> " [data-waits]", "marta")

    blocked_row = ~s([data-case="#{blocked.case_id}"])
    assert has_element?(view, blocked_row <> " [data-mark=blocked]")
    assert has_element?(view, blocked_row <> " [data-waits]", "Partner")
  end

  test "WF32 the case shows its phases with durations, the history and the diagram", %{conn: conn} do
    offers()
    started = start!("projects", "Acme")
    %{case: %{next_work_id: send}} = close!("ana", started.work_id)
    take!("marta", send)

    {:ok, _} =
      Update.run(deps(), "marta", %{
        request_id: req(),
        id: send,
        state: :blocked,
        reason: "Wrong figures."
      })

    {:ok, view, _} = live(conn, "/n/estudio/cases/#{started.case_id}")

    assert has_element?(view, "h1", "Acme")
    assert has_element?(view, "#case-steps [data-step]", "Draft")
    assert has_element?(view, "#case-steps [data-duration]", "min")
    assert has_element?(view, "#case-history", "Wrong figures.")
    assert has_element?(view, ~s(svg#case-diagram [data-edge="advance"]))
    assert has_element?(view, ~s(svg#case-diagram [data-edge="blocked"]))
    assert has_element?(view, ~s(svg#case-diagram [data-current]), "Draft")
    assert has_element?(view, "#case-phases", "Send")
    refute has_element?(view, "main form")
    refute has_element?(view, "[phx-click=cancel]")
  end

  test "WF32 nothing of an area the person cannot see, nor unapproved text", %{
    conn: conn,
    owner: owner
  } do
    created = offers()
    started = start!("projects", "Acme")
    workflow!("salaries", "Payroll", [phase("Pay", %{responsible: %{person: "marta"}})])
    hidden = start!("salaries", "Bonus of Luis")

    {:ok, _} =
      Revise.run(deps(), "marta", %{
        request_id: req(),
        id: created.workflow_id,
        name: "Secret new offers",
        phases: [phase("Unapproved phase", %{})]
      })

    {:ok, view, html} = live(conn, "/n/estudio/cases")
    assert has_element?(view, ~s([data-case="#{started.case_id}"]))
    refute html =~ "Bonus of Luis"
    refute html =~ "salaries"

    {:ok, _, html} = live(conn, "/n/estudio/cases/#{started.case_id}")
    refute html =~ "Unapproved"
    refute html =~ "Secret new offers"

    {:ok, _, html} = live(conn, "/n/estudio/cases/#{hidden.case_id}")
    refute html =~ "Bonus of Luis"
    assert html =~ "cj-notice cj-error"

    {:ok, view, _} = live(owner, "/n/estudio/cases")
    assert has_element?(view, ~s([data-case="#{hidden.case_id}"]))
  end

  test "WF36 the history shows that the case was resumed, in en and es", %{conn: conn} do
    workflow!("projects", "One", [phase("Only", %{})])
    started = start!("projects", "Acme")

    {:ok, _} =
      Close.run(deps(), "ana", %{
        request_id: req(),
        id: started.work_id,
        outcome: :rejected,
        reason: "No."
      })

    {:ok, _} = Resume.run(deps(), "marta", %{request_id: req(), id: started.case_id})

    for {locale, text} <- [
          {"en", "Case resumed on phase Only"},
          {"es", "Caso reanudado en la fase Only"}
        ] do
      conn = Plug.Conn.put_req_header(conn, "accept-language", locale)
      {:ok, view, _} = live(conn, "/n/estudio/cases/#{started.case_id}")
      assert has_element?(view, "#case-history", text)
    end
  end

  test "WF65 the panel shows the change of version and the steps of gone phases, in en and es", %{
    conn: conn
  } do
    created = workflow!("projects", "Two", [phase("Draft", %{next: "Send"}), phase("Send", %{})])
    started = start!("projects", "Acme")
    %{case: %{next_work_id: handed}} = close!("ana", started.work_id)

    {:ok, revised} =
      Revise.run(deps(), "marta", %{
        request_id: req(),
        id: created.workflow_id,
        phases: [phase("Deliver", %{responsible: %{person: "marta"}})]
      })

    approve!(revised.version_id)

    {:ok, %{status: :upgraded}} =
      Upgrade.run(deps(), "marta", %{request_id: req(), id: started.case_id, phase: "Deliver"})

    for {locale, text} <- [
          {"en", "Moved from version 1 to 2; phase Send is now Deliver"},
          {"es", "Pasa de la versión 1 a la 2; la fase Send es ahora Deliver"}
        ] do
      conn = Plug.Conn.put_req_header(conn, "accept-language", locale)
      {:ok, view, _} = live(conn, "/n/estudio/cases/#{started.case_id}")
      assert has_element?(view, "#case-history", text)
      assert has_element?(view, ~s(#case-steps [data-step="Draft"]))
      assert has_element?(view, ~s(#case-steps [data-step="Deliver"]))
    end

    for {locale, text} <- [
          {"en", "Handed from ana to marta by a new version of the workflow"},
          {"es", "Pasa de ana a marta por una versión nueva del flujo"}
        ] do
      conn = Plug.Conn.put_req_header(conn, "accept-language", locale)
      {:ok, view, _} = live(conn, "/n/estudio/work/#{handed}")
      assert has_element?(view, "#work-history", text)
    end
  end

  test "WF32 done cases are listed on demand, and the menu leads to the panel", %{conn: conn} do
    workflow!("projects", "One", [phase("Only", %{})])
    started = start!("projects", "Acme")
    close!("ana", started.work_id)

    {:ok, view, _} = live(conn, "/n/estudio/cases")
    refute has_element?(view, ~s([data-case="#{started.case_id}"]))

    {:ok, view, _} = live(conn, "/n/estudio/cases?estado=todos")
    assert has_element?(view, ~s([data-case="#{started.case_id}"]))

    {:ok, view, _} = live(conn, "/n/estudio")
    assert has_element?(view, ~s(a[href="/n/estudio/cases"]))
  end
end
