defmodule TejenteWeb.CasesLiveTest do
  # WF32 (ADR-082): the panel of cases, read only, in a network of simulation this test creates.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Cases.Application.{Attach, Detach, Resume, Start, Upgrade}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Entities.Application.Create, as: CreateEntity
  alias Tejente.Knowledge.Entities.Application.DeclareType
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Work.Application.{Close, Update}
  alias Tejente.Knowledge.Work.Application.Create, as: CreateWork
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

  # one of each type hung from a case of `projects` by marta, seen by everybody in the network
  defp hang_all(case_id, areas) do
    d = deps()
    in_area = fn area, fun -> d.uow.in_area(d.scope, area, fun) end

    for area <- areas do
      {:ok, _} =
        DeclareType.run(d, "marta", %{
          request_id: req(),
          area: area,
          name: "client",
          kind: :generic
        })

      {:ok, %{entity_id: entity}} =
        CreateEntity.run(d, "marta", %{
          request_id: req(),
          area: area,
          type: "client",
          name: "Lumen #{area}"
        })

      {:ok, %{work_id: work}} =
        CreateWork.run(d, "marta", %{request_id: req(), area: area, title: "Call #{area}"})

      claim = Helpers.claim("claim_#{area}", area: area, text: "Discount of #{area}")
      claim = %{claim | visibility: visibility(area)}
      gap = Helpers.gap("gap_#{area}", area: area, question: "Who signs in #{area}?")

      pointer =
        Helpers.pointer("pointer_#{area}",
          area: area,
          destination: entity,
          name: "Balance of #{area}",
          state: :active
        )

      document =
        Helpers.document("doc_#{area}", area: area, title: "Minutes of #{area}")

      :ok = in_area.(area, &d.claims.save(&1, claim))
      :ok = in_area.(area, &d.gaps.save(&1, gap))
      :ok = in_area.(area, &d.pointers.save(&1, pointer))
      :ok = in_area.(area, &d.documents.save(&1, document))

      for {type, id} <- [
            claim: claim.id,
            document: document.id,
            pointer: pointer.id,
            work: work,
            gap: gap.id,
            entity: entity
          ] do
        {:ok, _} =
          Attach.run(d, "marta", %{
            request_id: req(),
            id: case_id,
            target: %{type: type, id: id}
          })
      end

      %{claim: claim.id, document: document.id, pointer: pointer.id, work: work, entity: entity}
    end
  end

  defp visibility("salaries"), do: "role:partner"
  defp visibility(_area), do: "internal"

  test "WF77 the screen shows type, name, state and link of what hangs, a gap with no link", %{
    conn: conn
  } do
    workflow!("projects", "One", [phase("Only", %{})])
    started = start!("projects", "Acme")
    [ids] = hang_all(started.case_id, ["projects"])

    for {locale, types, states, history} <- [
          {"en", ~w(Claim Document Pointer Work Gap Entity), ["State: open", "not yet answered"],
           "Attached (Work): Call projects"},
          {"es", ~w(Ficha Documento Puntero Trabajo Hueco Entidad), ["Estado:", "sin responder"],
           "Adjunto añadido (Trabajo): Call projects"}
        ] do
      conn = Plug.Conn.put_req_header(conn, "accept-language", locale)
      {:ok, view, _} = live(conn, "/n/estudio/cases/#{started.case_id}")

      rows =
        Enum.zip([
          ~w(claim document pointer work gap entity),
          types,
          [
            "Discount of projects",
            "Minutes of projects",
            "Balance of projects",
            "Call projects",
            "Who signs in projects?",
            "Lumen projects"
          ]
        ])

      for {type, word, name} <- rows do
        row = ~s(#case-attachments [data-type="#{type}"])
        assert has_element?(view, row, word)
        assert has_element?(view, row, name)
      end

      for {type, page} <- [
            claim: "claims",
            document: "documents",
            pointer: "pointers",
            work: "work",
            entity: "entities"
          ] do
        link =
          ~s(#case-attachments [data-type="#{type}"] a[href="/n/estudio/#{page}/#{ids[type]}"])

        assert has_element?(view, link)
      end

      refute has_element?(view, ~s(#case-attachments [data-type="gap"] a))
      [work_state, gap_state] = states
      assert has_element?(view, ~s(#case-attachments [data-type="work"] [data-state]), work_state)
      assert has_element?(view, ~s(#case-attachments [data-type="gap"] [data-state]), gap_state)
      refute has_element?(view, ~s(#case-attachments [data-type="claim"] [data-state]))
      assert has_element?(view, "#case-history", history)
      refute has_element?(view, "main form")
    end
  end

  test "WF77 an empty case says so and a long name is cut, in en and es", %{conn: conn} do
    workflow!("projects", "One", [phase("Only", %{})])
    started = start!("projects", "Acme")

    for {locale, heading, empty} <- [
          {"en", "Attachments", "Nothing hangs from this case."},
          {"es", "Adjuntos", "No cuelga nada de este caso."}
        ] do
      conn = Plug.Conn.put_req_header(conn, "accept-language", locale)
      {:ok, view, _} = live(conn, "/n/estudio/cases/#{started.case_id}")
      assert has_element?(view, "#case-attachments h2", heading)
      assert has_element?(view, "#case-attachments", empty)
    end

    long = String.duplicate("a", 159) <> "TAIL of the title"

    {:ok, %{work_id: work}} =
      CreateWork.run(deps(), "marta", %{request_id: req(), area: "projects", title: long})

    {:ok, _} =
      Attach.run(deps(), "marta", %{
        request_id: req(),
        id: started.case_id,
        target: %{type: :work, id: work}
      })

    {:ok, view, html} = live(conn, "/n/estudio/cases/#{started.case_id}")
    assert has_element?(view, "#case-attachments a", String.duplicate("a", 159) <> "…")
    refute html =~ "TAIL"
    refute has_element?(view, "#case-attachments", "Nothing hangs")
  end

  test "WF77 a long name is cut between words, unless that would leave little of it", %{
    conn: conn
  } do
    workflow!("projects", "One", [phase("Only", %{})])
    started = start!("projects", "Acme")
    words = String.duplicate("a", 150)

    for {title, shown} <- [
          {words <> " reason and date", words <> " reason…"},
          {words <> " exactly9 and more", words <> " exactly9…"},
          {"See " <> String.duplicate("b", 190), "See " <> String.duplicate("b", 155) <> "…"}
        ] do
      {:ok, %{work_id: work}} =
        CreateWork.run(deps(), "marta", %{request_id: req(), area: "projects", title: title})

      {:ok, _} =
        Attach.run(deps(), "marta", %{
          request_id: req(),
          id: started.case_id,
          target: %{type: :work, id: work}
        })

      {:ok, view, _} = live(conn, "/n/estudio/cases/#{started.case_id}")
      link = view |> element(~s(#case-attachments [data-attachment="#{work}"] a)) |> render()
      assert link =~ ">" <> shown <> "<"
    end
  end

  test "WF71 the screen and its history show a person only what they see", %{
    conn: conn,
    owner: owner
  } do
    workflow!("projects", "One", [phase("Only", %{})])
    started = start!("projects", "Acme")
    [_seen, hidden] = hang_all(started.case_id, ["projects", "salaries"])

    {:ok, _} =
      Detach.run(deps(), "marta", %{
        request_id: req(),
        id: started.case_id,
        target: %{type: :work, id: hidden.work}
      })

    [conn, owner] =
      Enum.map([conn, owner], &Plug.Conn.put_req_header(&1, "accept-language", "en"))

    {:ok, _, html} = live(owner, "/n/estudio/cases/#{started.case_id}")
    assert html =~ "of salaries"
    assert html =~ "Taken off (Work): Call salaries"

    {:ok, _, html} = live(conn, "/n/estudio/cases/#{started.case_id}")
    assert html =~ "Discount of projects"
    assert html =~ "Attached (Work): Call projects"
    refute html =~ "salaries"
    refute html =~ "Taken off"
    for {_type, id} <- hidden, do: refute(html =~ id)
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
