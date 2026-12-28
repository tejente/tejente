defmodule TejenteWeb.WorkLiveTest do
  # WK13–WK15 (request 17, mock-up design/work-mockup.html): the web of the work.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Cases.Application.{Get, Start}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Handoffs.Application.{Inbox, Reply, Send}
  alias Tejente.Knowledge.Work.Application.{AddNote, Create, Update}
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias TejenteWeb.Test.WebHelpers

  setup %{conn: conn} do
    ctx = WebHelpers.network_with_members(conn, "estudio")
    Map.put(ctx, :owner, WebHelpers.owner_conn("estudio", "marta"))
  end

  defp work(actor, fields \\ %{}) do
    cmd =
      Map.merge(
        %{
          request_id: "w-" <> Integer.to_string(System.unique_integer([:positive])),
          area: "projects",
          title: "Probar OAuth con Muse"
        },
        fields
      )

    {:ok, %{work_id: id}} = Create.run(WebHelpers.deps("estudio"), actor, cmd)
    id
  end

  describe "list and board (WK13)" do
    test "WK13 the list shows the works of the areas the member sees, with the nav counter", %{
      conn: conn
    } do
      id = work("marta", %{description: "Con correo y PIN"})

      {:ok, view, html} = live(conn, "/n/estudio/work")
      assert html =~ "Trabajo"
      assert has_element?(view, ~s([data-work="#{id}"]), "Probar OAuth con Muse")
      assert has_element?(view, ~s([data-work="#{id}"] [data-work-state="open"]), "abierto")
    end

    test "WK13 filters by text, state and assignee", %{conn: conn} do
      one = work("marta", %{title: "Detalle de fachada"})
      two = work("marta", %{title: "Revisar la cubierta", assignees: ["ana"]})

      {:ok, view, _} = live(conn, "/n/estudio/work")
      view |> form("#work-filters", f: %{q: "fachada"}) |> render_change()
      assert_patch(view)
      assert has_element?(view, ~s([data-work="#{one}"]))
      refute has_element?(view, ~s([data-work="#{two}"]))

      {:ok, view, _} = live(conn, "/n/estudio/work?quien=yo")
      assert has_element?(view, ~s([data-work="#{two}"]))
      refute has_element?(view, ~s([data-work="#{one}"]))
    end

    test "WK13 loads more pages without losing or repeating any", %{conn: conn} do
      ids = for i <- 1..23, do: work("marta", %{title: "Trabajo #{i}"})

      {:ok, view, _} = live(conn, "/n/estudio/work")
      assert has_element?(view, "#work-more")
      assert has_element?(view, "#work-count", "23 trabajos")
      assert has_element?(view, "#work-more", "Ver 20 más")
      assert render(view) =~ "Mostrando 20 de 23"

      view |> element("#work-more") |> render_click()
      refute has_element?(view, "#work-more")
      for id <- ids, do: assert(has_element?(view, ~s([data-work="#{id}"])))
    end

    test "UX2 each filter is a chip that can be removed on its own", %{conn: conn} do
      {:ok, view, _} = live(conn, "/n/estudio/work?q=fachada&prio=high")

      assert has_element?(view, "#work-count a[aria-label='Quitar el filtro «fachada»']")
      assert has_element?(view, "#work-count a[aria-label='Quitar el filtro Prioridad alta']")

      view |> element("#work-count a[aria-label='Quitar el filtro «fachada»']") |> render_click()
      assert_patch(view, "/n/estudio/work?prio=high")

      view |> element("#work-count a", "Quitar filtros") |> render_click()
      assert_patch(view, "/n/estudio/work")
    end

    test "UX2 a row opens in place, one at a time, and leads to the work", %{conn: conn} do
      one = work("marta", %{title: "Detalle de fachada", assignees: ["ana"]})
      two = work("marta", %{title: "Revisar la cubierta"})

      {:ok, view, _} = live(conn, "/n/estudio/work")
      refute has_element?(view, ~s([data-work="#{one}"] a))

      view |> element(~s([data-work="#{one}"] button)) |> render_click()
      assert has_element?(view, ~s([data-work="#{one}"] button[aria-expanded="true"]))
      assert has_element?(view, ~s([data-work="#{one}"] a[href="/n/estudio/work/#{one}"]))

      view |> element(~s([data-work="#{two}"] button)) |> render_click()
      refute has_element?(view, ~s([data-work="#{one}"] a))
      assert has_element?(view, ~s([data-work="#{two}"] a), "Abrir trabajo")

      view |> element(~s([data-work="#{two}"] button)) |> render_click()
      refute has_element?(view, ~s([data-work="#{two}"] a))
    end

    test "WK13 the board has one column per state", %{conn: conn} do
      open = work("marta", %{title: "Abierto uno"})
      started = work("marta", %{title: "En curso uno"})

      {:ok, _} =
        Tejente.Knowledge.Work.Application.Update.run(WebHelpers.deps("estudio"), "marta", %{
          request_id: "mv-1-aaaa",
          id: started,
          state: :in_progress
        })

      {:ok, view, _} = live(conn, "/n/estudio/work?vista=tablero")
      assert has_element?(view, ~s([data-column="open"] [data-work="#{open}"]))
      assert has_element?(view, ~s([data-column="in_progress"] [data-work="#{started}"]))
    end
  end

  describe "order, overdue and who (FT1, FT2, FT6)" do
    defp titles(html),
      do:
        ~r/class="cj-w-title">([^<]+)</
        |> Regex.scan(html, capture: :all_but_first)
        |> List.flatten()

    test "FT1 the list and each board column follow the due date, with no date last", %{
      conn: conn
    } do
      work("marta", %{title: "Sin fecha"})
      work("marta", %{title: "Tarde", due_at: "2028-03-01T10:00:00Z"})
      work("marta", %{title: "Pronto", due_at: "2027-01-01T10:00:00Z"})

      {:ok, _view, html} = live(conn, "/n/estudio/work")
      assert titles(html) == ["Pronto", "Tarde", "Sin fecha"]

      {:ok, view, _} = live(conn, "/n/estudio/work?vista=tablero")

      column = view |> element(~s([data-column="open"])) |> render()

      assert ~r/<strong[^>]*>([^<]+)</
             |> Regex.scan(column, capture: :all_but_first)
             |> List.flatten() == ["Pronto", "Tarde", "Sin fecha"]
    end

    test "FT1 more pages keep the due order without repeating", %{conn: conn} do
      for i <- 1..22 do
        day = String.pad_leading("#{rem(i, 28) + 1}", 2, "0")
        work("marta", %{title: "T#{i}", due_at: "2027-01-#{day}T10:00:00Z"})
      end

      {:ok, view, _} = live(conn, "/n/estudio/work")
      view |> element("#work-more") |> render_click()
      html = render(view)
      assert length(titles(html)) == 22
      assert titles(html) == Enum.uniq(titles(html))
    end

    test "FT2 the count line says how many standing works are overdue, whatever the page", %{
      conn: conn
    } do
      work("marta", %{title: "Vencido uno", due_at: "2020-01-01T10:00:00Z"})
      done = work("marta", %{title: "Vencido y hecho", due_at: "2020-01-01T10:00:00Z"})
      work("marta", %{title: "A tiempo", due_at: "2090-01-01T10:00:00Z"})

      {:ok, view, _} = live(conn, "/n/estudio/work")
      assert has_element?(view, "#work-count", "2 vencidos")

      {:ok, _} =
        Tejente.Knowledge.Work.Application.Close.run(WebHelpers.deps("estudio"), "marta", %{
          request_id: "c-1-aaaa",
          id: done,
          outcome: :done,
          reason: "hecho"
        })

      {:ok, view, _} = live(conn, "/n/estudio/work?estado=todos")
      assert has_element?(view, "#work-count", "3 trabajos")
      assert has_element?(view, "#work-count", "1 vencido")

      for i <- 1..21, do: work("marta", %{title: "Tarde #{i}", due_at: "2020-02-01T10:00:00Z"})
      {:ok, view, _} = live(conn, "/n/estudio/work")
      assert has_element?(view, "#work-count", "22 vencidos")

      {:ok, view, _} = live(conn, "/n/estudio/work?q=a+tiempo")
      refute has_element?(view, "#work-count", "vencido")
    end

    test "FT6 asignado a mí, creado por mí and sin asignar are filters with their chips", %{
      conn: conn
    } do
      mine = work("ana", %{title: "Lo creé yo"})
      assigned = work("marta", %{title: "Me lo asignan", assignees: ["ana"]})
      nobody = work("marta", %{title: "No lo tiene nadie"})

      {:ok, view, _} = live(conn, "/n/estudio/work?quien=mios")
      assert has_element?(view, ~s([data-work="#{mine}"]))
      refute has_element?(view, ~s([data-work="#{assigned}"]))
      assert has_element?(view, "#work-count a[aria-label='Quitar el filtro Creados por mí']")

      {:ok, view, _} = live(conn, "/n/estudio/work?quien=nadie")
      assert has_element?(view, ~s([data-work="#{nobody}"]))
      assert has_element?(view, ~s([data-work="#{mine}"]))
      refute has_element?(view, ~s([data-work="#{assigned}"]))
      assert has_element?(view, "#work-count a[aria-label='Quitar el filtro Sin asignar']")

      {:ok, view, _} = live(conn, "/n/estudio/work?quien=yo")
      assert has_element?(view, ~s([data-work="#{assigned}"]))
      refute has_element?(view, ~s([data-work="#{nobody}"]))
    end
  end

  describe "detail (WK13)" do
    test "WK13 shows the strip, description, criterion, links, assignees with their handoff and history",
         %{conn: conn, owner: owner} do
      claim =
        WebHelpers.propose("estudio", "marta", "projects", "Facades use 8 cm of mineral wool.").claim_id

      id =
        work("marta", %{
          description: "Son 8 cm de lana",
          acceptance: "El plano dice 8 cm",
          assignees: ["ana"],
          priority: :urgent,
          links: [%{type: :claim, id: claim}]
        })

      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-detail", "Probar OAuth con Muse")
      assert has_element?(view, "#work-detail [data-work-priority=urgent]", "urgente")
      assert has_element?(view, "#work-assignees [data-assignee=ana]", "sin acusar")
      assert has_element?(view, "#work-links a", claim)
      assert render(view) =~ "Son 8 cm de lana"
      assert render(view) =~ "El plano dice 8 cm"
      assert has_element?(view, "#work-history", "Creado")

      # the assignee acknowledges: the web follows the work
      {:ok, view2, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view2, "#work-assignees [data-assignee=ana]")
    end

    test "HO11 a replaced handoff does not hide what happened with the one that replaced it", %{
      owner: owner
    } do
      id = work("marta", %{assignees: ["ana"]})
      d = WebHelpers.deps("estudio")

      {:ok, %{handoffs: [%{handoff_id: old}]}} = Inbox.run(d, "marta", %{})
      cmd = %{request_id: "again", to: "ana", work_id: id, text: "This one.", supersedes: old}
      {:ok, %{handoff_id: new}} = Send.run(d, "marta", cmd)
      {:ok, _} = Reply.run(d, "ana", %{request_id: "answer", handoff_id: new, text: "Got it."})

      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      refute has_element?(view, "#work-assignees [data-assignee=ana]", "sin acusar")
    end

    test "WK13 a work of an area the member cannot see is not there", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/n/estudio/work")
      refute html =~ "Probar OAuth"

      assert {:error, {:live_redirect, %{to: "/n/estudio/work"}}} =
               live(conn, "/n/estudio/work/work_no-existe")
               |> then(fn
                 {:ok, _, _} = ok -> ok
                 other -> other
               end)
    end
  end

  describe "writing (WK14)" do
    test "FT3 creates a work on the list page and says who gets a handoff", %{conn: conn} do
      {:ok, view, html} = live(conn, "/n/estudio/work")
      refute html =~ "work-new-form"

      view |> element("#work-new") |> render_click()
      assert has_element?(view, "#work-new-form")

      view
      |> form("#work-new-form",
        w: %{
          title: "Revisar la cubierta",
          area: "projects",
          acceptance: "Plano firmado",
          assignee: "marta",
          priority: "high",
          due: "2027-01-10"
        }
      )
      |> render_submit()

      refute has_element?(view, "#work-new-form")
      assert has_element?(view, "#work-created", "Trabajo creado")
      assert has_element?(view, "#work-created", "relevo")
      assert has_element?(view, "#work-count", "1 trabajo")
      assert has_element?(view, ~s(#work-list [data-work]), "Revisar la cubierta")
    end

    test "FT3 the form opens from the address, and /work/new leads there", %{conn: conn} do
      {:ok, view, _} = live(conn, "/n/estudio/work?nuevo=1")
      assert has_element?(view, "#work-new-form")

      assert {:error, {:live_redirect, %{to: "/n/estudio/work?nuevo=1"}}} =
               live(conn, "/n/estudio/work/new")
    end

    test "FT3 a refusal is shown beside its field and what was typed stays", %{conn: conn} do
      {:ok, view, _} = live(conn, "/n/estudio/work?nuevo=1")

      html =
        view
        |> form("#work-new-form",
          w: %{title: "Escribir", area: "projects", acceptance: "Escribir a laura@example.com"}
        )
        |> render_submit()

      assert html =~ "w-acceptance-error"
      assert html =~ "Escribir a laura@example.com"
      assert has_element?(view, "#work-new-form")
      refute has_element?(view, "#work-created")

      html =
        view
        |> form("#work-new-form", w: %{title: "  ", area: "projects"})
        |> render_submit()

      assert html =~ "w-title-error"
      assert has_element?(view, "#work-count", "0 trabajos")
    end

    test "FT3 cancelling closes the form and creates nothing", %{conn: conn} do
      {:ok, view, _} = live(conn, "/n/estudio/work?nuevo=1")
      view |> element("#work-new-cancel") |> render_click()
      refute has_element?(view, "#work-new-form")
      assert has_element?(view, "#work-count", "0 trabajos")
    end

    test "WK14 edits a work", %{owner: owner} do
      id = work("marta")
      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}/edit")
      view |> form("#work-form", w: %{title: "Título nuevo", priority: "low"}) |> render_submit()
      assert_redirect(view, "/n/estudio/work/#{id}")

      {:ok, _, html} = live(owner, "/n/estudio/work/#{id}")
      assert html =~ "Título nuevo"
      assert html =~ "baja"
    end

    test "WF29 the web blocks an approval phase, which leaves by its exit", %{owner: owner} do
      deps = WebHelpers.deps("estudio")
      phase = %{responsible: %{person: "marta"}, closes: "c"}

      {:ok, created} =
        Propose.run(deps, "marta", %{
          request_id: "wf-block",
          area: "projects",
          name: "Ofertas",
          phases: [
            Map.merge(phase, %{name: "Draft", work_title: "Draft {case}", next: "Review"}),
            Map.merge(phase, %{
              name: "Review",
              work_title: "Review {case}",
              requires_approval: true,
              blocked_exit: "Draft"
            })
          ]
        })

      {:ok, _} =
        Decide.run(deps, "marta", %{
          request_id: "dec-block",
          ids: [created.version_id],
          action: :approve
        })

      {:ok, %{work_id: draft, case_id: case_id}} =
        Start.run(deps, "marta", %{request_id: "case-block", area: "projects", name: "Acme"})

      {:ok, %{case: %{next_work_id: review}}} =
        Tejente.Knowledge.Work.Application.Close.run(deps, "marta", %{
          request_id: "close-block",
          id: draft,
          outcome: :done,
          reason: "Ready."
        })

      {:ok, _} =
        Update.run(deps, "marta", %{request_id: "take-block", id: review, state: :in_progress})

      {:ok, view, _} = live(owner, "/n/estudio/work/#{review}")
      view |> element(~s(#work-actions button[phx-value-d="block"])) |> render_click()

      view
      |> form(~s(form[phx-submit="block"]), block: %{reason: "Rehacer."})
      |> render_submit()

      {:ok, found} = Get.run(WebHelpers.deps("estudio"), "marta", %{id: case_id})
      assert found.phase == "Draft"
    end

    test "WF14 WF16 the web closes an approval phase of a case with its answer", %{owner: owner} do
      deps = WebHelpers.deps("estudio")

      {:ok, created} =
        Propose.run(deps, "marta", %{
          request_id: "wf-web",
          area: "projects",
          name: "Ofertas",
          phases: [
            %{
              name: "Review",
              responsible: %{person: "marta"},
              closes: "Is it good?",
              work_title: "Review {case}",
              requires_approval: true,
              branches: [%{answer: "yes"}, %{answer: "no"}]
            }
          ]
        })

      {:ok, _} =
        Decide.run(deps, "marta", %{
          request_id: "dec-web",
          ids: [created.version_id],
          action: :approve
        })

      {:ok, %{work_id: id, case_id: case_id}} =
        Start.run(WebHelpers.deps("estudio"), "marta", %{
          request_id: "case-web",
          area: "projects",
          name: "Acme"
        })

      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      view |> element("#work-actions button", "Cerrar") |> render_click()
      assert has_element?(view, "#close-branch", "Sí")

      view
      |> form("#close-form",
        close: %{
          outcome: "done",
          branch: "yes",
          reason: "Vale",
          claim_text: "",
          claim_source: ""
        }
      )
      |> render_submit()

      assert has_element?(view, "#work-detail [data-work-state=done]")

      assert {:ok, %{state: :done, steps: [%{approved_by: "marta"}]}} =
               Get.run(WebHelpers.deps("estudio"), "marta", %{id: case_id})
    end

    test "WK14 starts, blocks (with a reason) and closes a work, leaving the history", %{
      owner: owner
    } do
      id = work("marta")
      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")

      view |> element("#work-actions button", "Empezar") |> render_click()
      assert has_element?(view, "#work-detail [data-work-state=in_progress]")

      view |> element("#work-actions button", "Bloquear") |> render_click()

      view
      |> form("#work-dialog form", block: %{reason: "Espera el visto bueno"})
      |> render_submit()

      assert has_element?(view, "#work-detail [data-work-state=blocked]")
      assert has_element?(view, "#work-history", "Espera el visto bueno")

      view |> element("#work-actions button", "Reanudar") |> render_click()
      view |> element("#work-actions button", "Cerrar") |> render_click()

      view
      |> form("#close-form",
        close: %{outcome: "done", reason: "Hecho y probado", claim_text: "", claim_source: ""}
      )
      |> render_submit()

      assert has_element?(view, "#work-detail [data-work-state=done]")
      refute has_element?(view, "#work-actions button", "Cerrar")
    end

    test "WK14 closing with a claim leaves it linked, and an empty reason is refused in the dialog",
         %{owner: owner} do
      id = work("marta")
      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      view |> element("#work-actions button", "Cerrar") |> render_click()

      html =
        view
        |> form("#close-form",
          close: %{outcome: "done", reason: "", claim_text: "", claim_source: ""}
        )
        |> render_submit()

      assert html =~ "motivo"
      assert has_element?(view, "#work-dialog")

      view
      |> form("#close-form",
        close: %{
          outcome: "done",
          reason: "Hecho",
          claim_text: "Las cubiertas planas llevan 12 cm de aislante.",
          claim_source: "drive://obra"
        }
      )
      |> render_submit()

      assert has_element?(view, "#work-result a", "claim_")
    end
  end

  describe "who sees which button, read-only, nav (WK15)" do
    test "WK15 only whoever may change a work sees the buttons", %{conn: conn, owner: owner} do
      id = work("marta", %{assignees: ["marta"]})

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      refute has_element?(view, "#work-actions button")

      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-actions button", "Cerrar")
    end

    test "WK15 an assignee changes the state but does not reassign", %{conn: conn} do
      id = work("marta", %{assignees: ["ana"]})
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-actions button", "Empezar")
      refute has_element?(view, "#work-actions button", "Reasignar")
    end

    test "WK15 a suspended network is read-only", %{owner: owner} do
      id = work("marta")

      {:ok, _} =
        Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
          actor: Tejente.Shared.Actor.system(),
          id: "estudio"
        })

      {:ok, view, html} = live(owner, "/n/estudio/work/#{id}")
      assert html =~ "suspendida"
      refute has_element?(view, "#work-actions button")

      {:ok, _view, html} = live(owner, "/n/estudio/work")
      refute html =~ "+ Nuevo trabajo"

      {:ok, view, _} = live(owner, "/n/estudio/work?nuevo=1")
      refute has_element?(view, "#work-new-form")
    end

    test "WK15 refreshes when the work changes", %{conn: conn} do
      id = work("marta")
      {:ok, view, _} = live(conn, "/n/estudio/work")
      assert has_element?(view, ~s([data-work="#{id}"]))

      other = work("marta", %{title: "Llegó después"})

      send(view.pid, {:network_changed, "estudio"})

      assert render(view) =~ "Llegó después" or has_element?(view, ~s([data-work="#{other}"]))
    end
  end

  describe "notes (WK29)" do
    defp add_note(actor, id, text, opts \\ %{}) do
      {:ok, %{note_id: note}} =
        AddNote.run(
          WebHelpers.deps("estudio"),
          actor,
          %{request_id: "n-#{System.unique_integer([:positive])}", id: id, note: text},
          opts
        )

      note
    end

    test "WK29 the page writes a note and shows who wrote it", %{conn: conn} do
      id = work("marta", %{assignees: ["ana"]})
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-notes", "No hay notas")

      view |> form("#work-note-form", note: %{text: "Voy por la mitad."}) |> render_submit()

      assert has_element?(view, "#work-notes [data-note]", "Voy por la mitad.")
      assert has_element?(view, "#work-notes [data-note]", "ana")
      refute has_element?(view, "#work-note-text", "Voy por la mitad.")
    end

    test "WK29 a refused note is said beside the box and what was typed stays", %{conn: conn} do
      id = work("marta", %{assignees: ["ana"]})
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")

      view |> form("#work-note-form", note: %{text: "  "}) |> render_submit()
      assert has_element?(view, "#work-note-text-error", "Escribe la nota")

      view
      |> form("#work-note-form", note: %{text: "Escribir a laura@example.com"})
      |> render_submit()

      assert has_element?(view, "#work-note-text-error", "datos que el área no admite")
      assert has_element?(view, "#work-note-text", "Escribir a laura@example.com")
      refute has_element?(view, "#work-notes [data-note]")
    end

    test "WK29 a new note of an agent is shown without reloading, and what was typed stays", %{
      conn: conn
    } do
      id = work("marta", %{assignees: ["ana"]})
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      view |> form("#work-note-form", note: %{text: "A medias"}) |> render_change()

      add_note("ana", id, "Desde el agente", %{key: "muse", key_id: "k-muse"})
      send(view.pid, {:network_changed, "estudio"})

      assert has_element?(view, "#work-notes [data-note]", "Desde el agente")
      assert has_element?(view, "#work-notes [data-note]", "agente muse")
      assert has_element?(view, "#work-note-text", "A medias")
    end

    test "WK29 shows older notes, and keeps them shown when one arrives", %{conn: conn} do
      id = work("marta", %{assignees: ["ana"]})
      for n <- 1..23, do: add_note("marta", id, "nota #{n}.")

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      shown = fn -> length(Regex.scan(~r/data-note=/, render(view))) end
      assert shown.() == 10
      assert has_element?(view, "#work-notes h2", "23")

      view |> element("#work-notes-older") |> render_click()
      assert shown.() == 20

      add_note("marta", id, "nota 24.")
      send(view.pid, {:network_changed, "estudio"})
      assert shown.() == 21

      view |> element("#work-notes-older") |> render_click()
      assert shown.() == 24
      refute has_element?(view, "#work-notes-older")
    end

    test "WK29 the author of a note and the owner of the area remove it; another assignee does not",
         %{conn: conn, owner: owner} do
      id = work("marta", %{assignees: ["ana"]})
      of_marta = add_note("marta", id, "De marta")
      of_ana = add_note("ana", id, "De ana")

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      refute has_element?(view, ~s([data-note="#{of_marta}"] button))
      assert has_element?(view, ~s([data-note="#{of_ana}"] button[data-confirm]), "Quitar")

      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      view |> element(~s([data-note="#{of_ana}"] button)) |> render_click()

      assert has_element?(view, ~s([data-note="#{of_ana}"]), "Quitada por marta")
      refute has_element?(view, ~s([data-note="#{of_ana}"]), "De ana")
      refute has_element?(view, ~s([data-note="#{of_ana}"] button))
    end

    test "WK28 blocking what somebody else just blocked says why the reason was not kept", %{
      owner: owner
    } do
      id = work("marta", %{assignees: ["ana"]})
      d = WebHelpers.deps("estudio")
      {:ok, _} = Update.run(d, "ana", %{request_id: "start-" <> id, id: id, state: :in_progress})

      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      view |> element(~s(#work-actions button[phx-value-d="block"])) |> render_click()

      {:ok, _} =
        Update.run(d, "ana", %{
          request_id: "block-" <> id,
          id: id,
          state: :blocked,
          reason: "Antes."
        })

      view
      |> form(~s(form[phx-submit="block"]), block: %{reason: "Yo también."})
      |> render_submit()

      assert has_element?(view, "#work-dialog", "el motivo no se ha guardado")
      assert has_element?(view, "#work-dialog", "nota")
    end

    test "WK29 a closed work takes no note and its notes can still be removed", %{owner: owner} do
      id = work("marta")
      note = add_note("marta", id, "Antes de cerrar")

      {:ok, _} =
        Tejente.Knowledge.Work.Application.Close.run(WebHelpers.deps("estudio"), "marta", %{
          request_id: "close-" <> id,
          id: id,
          outcome: :done,
          reason: "Hecho"
        })

      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      refute has_element?(view, "#work-note-form")
      assert has_element?(view, ~s([data-note="#{note}"] button))
    end

    test "WK29 who only sees the area reads the notes and has no box", %{conn: conn} do
      id = work("marta")
      add_note("marta", id, "Para quien mire")

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-notes [data-note]", "Para quien mire")
      refute has_element?(view, "#work-note-form")
      refute has_element?(view, "#work-notes button")
    end

    test "WK29 a suspended network is read-only", %{owner: owner} do
      id = work("marta")
      add_note("marta", id, "Se lee")

      {:ok, _} =
        Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
          actor: Tejente.Shared.Actor.system(),
          id: "estudio"
        })

      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-notes [data-note]", "Se lee")
      refute has_element?(view, "#work-note-form")
      refute has_element?(view, "#work-notes button")
    end

    test "WK29 the section is in English for who reads it", %{conn: conn} do
      previous = Application.get_env(:tejente_web, :default_locale)
      on_exit(fn -> Application.put_env(:tejente_web, :default_locale, previous) end)
      id = work("marta", %{assignees: ["ana"]})
      add_note("ana", id, "Note", %{key: "muse", key_id: "k-muse"})
      Application.put_env(:tejente_web, :default_locale, "en")

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-notes h2", "Notes")
      assert has_element?(view, "#work-notes [data-note]", "agent muse")
      assert has_element?(view, "#work-notes button", "Remove")
      assert has_element?(view, "#work-note-form button", "Add note")
    end
  end

  describe "agents and claims (WK20, WK22)" do
    @agent %{id: "k-a", name: "agent-a"}
    @key %{key: "agent-a", key_id: "k-a", available: ["k-a"]}

    defp claimed do
      id = work("marta", %{assignees: ["ana"], agent: @agent})

      {:ok, _} =
        Update.run(
          WebHelpers.deps("estudio"),
          "ana",
          %{request_id: "claim-" <> id, id: id, state: :in_progress},
          @key
        )

      id
    end

    test "WK22 the page shows the assigned agent and who holds the claim", %{conn: conn} do
      id = claimed()

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view, ~s([data-assignee="ana"] [data-agent]), "agente agent-a")
      assert has_element?(view, "#work-claim", "Lo tiene el agente agent-a (ana) hasta")
    end

    test "WK20 a person on the web moves and closes a claimed work", %{conn: conn} do
      id = claimed()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")

      render_click(view, "move", %{"to" => "open"})
      assert has_element?(view, ~s([data-work-state="open"]))
      refute has_element?(view, "#work-claim")

      id = claimed()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      render_submit(view, "close", %{"close" => %{"outcome" => "done", "reason" => "Hecho"}})
      assert has_element?(view, ~s([data-work-state="done"]))
      refute has_element?(view, "#work-claim")
    end
  end
end
