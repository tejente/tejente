defmodule TejenteWeb.WorkWaitingLiveTest do
  # WK40–WK47 (SPRINT-145): what a work waits for, on the web. `vault` is an area only marta sees, and
  # ana holds `role:site-manager`.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Cases.Application.Start
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Work.Application.{Close, Create, Get, Update}
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @areas [
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{
      "id" => "vault",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", @areas)
    marta = AuthHelpers.create_user()
    McpHelpers.add_member("estudio", marta, "marta", ["role:partner"])
    {conn, ana} = AuthHelpers.log_in(conn)
    McpHelpers.add_member("estudio", ana, "ana", ["role:site-manager"])

    owner =
      Phoenix.ConnTest.init_test_session(Phoenix.ConnTest.build_conn(), %{
        "user_token" => marta.token
      })

    %{conn: conn, owner: owner}
  end

  defp deps, do: WebHelpers.deps("estudio")
  defp req, do: "r-#{System.unique_integer([:positive])}"

  defp work!(title, fields \\ %{}, actor \\ "marta") do
    cmd = Map.merge(%{request_id: req(), area: "projects", title: title}, fields)
    {:ok, %{work_id: id}} = Create.run(deps(), actor, cmd)
    id
  end

  defp update!(id, fields, actor \\ "marta") do
    {:ok, _} = Update.run(deps(), actor, Map.merge(%{request_id: req(), id: id}, fields))
  end

  defp close!(id, outcome \\ :done) do
    cmd = %{request_id: req(), id: id, outcome: outcome, reason: "Porque sí"}
    {:ok, _} = Close.run(deps(), "marta", cmd)
  end

  defp get!(id, actor \\ "marta") do
    {:ok, work} = Get.run(deps(), actor, %{id: id})
    work
  end

  # a work of ana that waits for two of marta's
  defp waiting! do
    legal = work!("Textos legales")
    photos = work!("Fotos de obra")
    id = work!("Publicar la web", %{assignees: ["ana"], depends_on: [legal, photos]})
    %{id: id, legal: legal, photos: photos}
  end

  defp refresh(view), do: send(view.pid, {:network_changed, "estudio"})
  defp row(id), do: ~s([data-work="#{id}"])
  defp mark(id), do: row(id) <> " [data-work-waiting]"
  defp html_of(view, selector), do: view |> element(selector) |> render()
  defp start(view), do: view |> element("#work-start") |> render_click()
  defp confirm(view), do: view |> element("#work-start-confirm") |> render_click()
  defp state(id), do: get!(id).state

  describe "the mark in the list and the board (WK40)" do
    test "WK40 a waiting work has it, in words, in the list and in the board", %{conn: conn} do
      %{id: id, legal: legal} = waiting!()

      for path <- ["/n/estudio/work", "/n/estudio/work?vista=tablero"] do
        {:ok, view, _} = live(conn, path)
        assert has_element?(view, mark(id), "En espera")
        assert has_element?(view, row(legal))
        refute has_element?(view, mark(legal))
      end

      {:ok, view, _} = live(conn, "/n/estudio/work")
      view |> element(row(id) <> " button") |> render_click()
      assert has_element?(view, row(id) <> " .cj-strip [data-work-waiting]", "En espera")
    end

    test "WK40 a started work that still depends on another has none", %{conn: conn} do
      %{id: id} = waiting!()
      update!(id, %{state: :in_progress})

      {:ok, view, _} = live(conn, "/n/estudio/work")
      assert has_element?(view, row(id))
      refute has_element?(view, mark(id))
    end

    test "WK40 it goes without reloading when the last dependency is done", %{conn: conn} do
      %{id: id, legal: legal, photos: photos} = waiting!()

      views =
        for path <- ["/n/estudio/work", "/n/estudio/work?vista=tablero"] do
          {:ok, view, _} = live(conn, path)
          view
        end

      close!(legal)
      Enum.each(views, &refresh/1)
      for view <- views, do: assert(has_element?(view, mark(id)))

      close!(photos)
      Enum.each(views, &refresh/1)

      for view <- views do
        assert has_element?(view, row(id))
        refute has_element?(view, mark(id))
      end
    end
  end

  describe "the page of a work (WK41)" do
    test "WK41 shows what it waits for and what depends on it, with title, state and link", %{
      conn: conn
    } do
      %{id: id, legal: legal, photos: photos} = waiting!()
      close!(legal)

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      link = fn other -> ~s(#work-waits a[href="/n/estudio/work/#{other}"]) end
      assert has_element?(view, link.(legal), "Textos legales")
      assert has_element?(view, link.(photos), "Fotos de obra")
      assert has_element?(view, ~s(#work-waits [data-dep="#{legal}"] [data-work-state="done"]))
      assert has_element?(view, ~s(#work-waits [data-dep="#{photos}"] [data-work-state="open"]))
      assert has_element?(view, "#work-detail [data-work-waiting]", "En espera")
      refute has_element?(view, "#work-stuck")
      refute has_element?(view, "#work-dependents")

      {:ok, view, _} = live(conn, "/n/estudio/work/#{photos}")

      assert has_element?(
               view,
               ~s(#work-dependents a[href="/n/estudio/work/#{id}"]),
               "Publicar la web"
             )

      assert has_element?(view, ~s(#work-dependents [data-work-state="open"]))
      refute has_element?(view, "#work-waits")
    end

    test "WK41 a work with no dependencies shows neither section", %{conn: conn} do
      id = work!("Sola")
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-detail", "Sola")
      refute has_element?(view, "#work-waits")
      refute has_element?(view, "#work-dependents")
      refute has_element?(view, "[data-work-waiting]")
    end

    test "WK41 one rejected or obsolete says that somebody has to decide", %{conn: conn} do
      %{id: id, legal: legal, photos: photos} = waiting!()
      close!(legal, :rejected)

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-stuck", "Textos legales")
      refute has_element?(view, "#work-stuck", "Fotos de obra")
      assert has_element?(view, "#work-stuck", "Alguien tiene que decidir")

      assert has_element?(
               view,
               "#work-stuck",
               "Trabajos que no se van a hacer: «Textos legales»."
             )

      assert has_element?(view, "#work-stuck", "pídeselo a tu agente")
      assert has_element?(view, "#work-waits h2", "Espera a")

      close!(photos, :obsolete)
      refresh(view)
      assert has_element?(view, "#work-stuck", "Fotos de obra")

      update!(id, %{remove_depends_on: [legal, photos]})
      refresh(view)
      refute has_element?(view, "#work-stuck")
      refute has_element?(view, "#work-waits")
    end

    test "WK41 a closed work keeps what it depended on and asks nobody to decide", %{conn: conn} do
      %{id: id, legal: legal} = waiting!()
      close!(legal, :rejected)
      close!(id, :obsolete)

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view, ~s(#work-waits [data-dep="#{legal}"]))
      refute has_element?(view, "#work-stuck")
      refute has_element?(view, "[data-work-waiting]")
    end

    test "WK41 shows twenty dependencies and a long title whole", %{conn: conn} do
      long = String.duplicate("A", 200)
      deps = for n <- 1..19, do: work!("Paso #{n}")
      deps = [work!(long) | deps]
      id = work!("Publicar", %{depends_on: deps})

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert length(Regex.scan(~r/data-dep=/, html_of(view, "#work-waits"))) == 20
      assert has_element?(view, "#work-waits .cj-w-dep", long)
    end

    test "WK41 says when more depend on it than it lists", %{conn: conn} do
      base = work!("Base")
      for n <- 1..101, do: work!("Encima #{n}", %{depends_on: [base]})

      {:ok, view, _} = live(conn, "/n/estudio/work/#{base}")
      assert length(Regex.scan(~r/data-dep=/, html_of(view, "#work-dependents"))) == 100
      assert has_element?(view, "#work-dependents", "Hay más")
    end
  end

  describe "of what cannot be seen (WK42)" do
    # ana's work waits for `count` works of `vault`
    defp hidden!(count) do
      secrets = for n <- 1..count, do: work!("Zanzibar #{n}", %{area: "vault"})
      id = work!("Publicar", %{assignees: ["ana"]})
      update!(id, %{add_depends_on: secrets, reason: "Por lo de Zanzibar"})
      %{id: id, secrets: secrets}
    end

    defp tells_nothing!(html, secrets) do
      for word <- ["Zanzibar", "vault" | secrets],
          do: refute(html =~ word, "#{word} in the page")

      html
    end

    test "WK42 neither the pages, the lists nor the confirmation name it", %{conn: conn} do
      %{id: id, secrets: secrets} = hidden!(2)

      {:ok, view, html} = live(conn, "/n/estudio/work/#{id}")
      tells_nothing!(html, secrets)
      assert has_element?(view, "#work-waits", "Algo que no puedes ver")
      refute has_element?(view, "#work-waits a")
      tells_nothing!(start(view), secrets)
      assert has_element?(view, "#work-dialog", "Algo que no puedes ver")

      for path <- ["/n/estudio/work", "/n/estudio/work?vista=tablero"] do
        {:ok, view, html} = live(conn, path)
        tells_nothing!(html, secrets)
        assert has_element?(view, mark(id))
      end

      for secret <- secrets, do: close!(secret, :rejected)
      {:ok, view, html} = live(conn, "/n/estudio/work/#{id}")
      tells_nothing!(html, secrets)
      refute has_element?(view, "#work-stuck")
    end

    test "WK42 the page is the same for one hidden as for two, whatever their state", %{
      conn: conn
    } do
      shown = fn %{id: id} ->
        {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
        section = html_of(view, "#work-waits")
        start(view)

        # the history entries carry the dates of each work
        history = view |> html_of("#work-history") |> String.replace(~r/·[^<]*/, "")
        {section, html_of(view, "#work-dialog"), history}
      end

      one = hidden!(1)
      two = hidden!(2)
      ended = hidden!(2)
      close!(hd(ended.secrets), :rejected)

      assert shown.(one) == shown.(two)
      assert shown.(one) == shown.(ended)
    end

    test "WK42 one seen and one hidden: the seen is named and the hidden comes last", %{
      conn: conn
    } do
      %{id: id} = hidden!(1)
      seen = work!("Textos legales")
      update!(id, %{add_depends_on: [seen]})

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")

      assert [_before, after_link] = String.split(html_of(view, "#work-waits"), "Textos legales")
      assert after_link =~ "Algo que no puedes ver"
    end

    test "WK42 a hidden one that depends on this leaves no trace", %{conn: conn} do
      base = work!("Base")
      secret = work!("Zanzibar", %{area: "vault", depends_on: [base]})

      {:ok, view, html} = live(conn, "/n/estudio/work/#{base}")
      tells_nothing!(html, [secret])
      refute has_element?(view, "#work-dependents")
    end
  end

  describe "starting a waiting work (WK43)" do
    test "WK43 asks first, saying what it waits for, and confirming starts it", %{conn: conn} do
      %{id: id} = waiting!()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")

      start(view)
      assert state(id) == :open
      assert has_element?(view, ~s(#work-dialog [role="dialog"][aria-labelledby="dlg-title"]))
      assert has_element?(view, "#work-dialog", "Textos legales")
      assert has_element?(view, "#work-dialog", "Fotos de obra")
      refute has_element?(view, "#work-start-changed")

      confirm(view)
      assert state(id) == :in_progress
      refute has_element?(view, "#work-dialog")
      assert has_element?(view, "#work-history", "aunque seguía en espera")
    end

    test "WK43 cancelling leaves it as it was, and so does Escape", %{conn: conn} do
      %{id: id} = waiting!()
      before = get!(id)
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")

      start(view)
      view |> element("#work-start-cancel") |> render_click()
      refute has_element?(view, "#work-dialog")

      start(view)
      view |> element("#work-dialog") |> render_keydown(%{"key" => "Escape"})
      refute has_element?(view, "#work-dialog")
      assert get!(id) == before

      # a confirmation of a dialog that was closed confirms nothing
      render_click(view, "start_confirm", %{})
      assert state(id) == :open
      assert has_element?(view, "#work-start-confirm")
    end

    test "WK43 a screen left open from before it waited is asked too", %{conn: conn} do
      id = work!("Publicar", %{assignees: ["ana"]})
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")

      legal = work!("Textos legales")
      update!(id, %{add_depends_on: [legal]})

      start(view)
      assert state(id) == :open
      assert has_element?(view, "#work-dialog", "Textos legales")
    end

    test "WK43 one that became free meanwhile just starts", %{conn: conn} do
      %{id: id, legal: legal, photos: photos} = waiting!()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      close!(legal)
      close!(photos)

      start(view)
      assert state(id) == :in_progress
      refute has_element?(view, "#work-dialog")
      refute has_element?(view, "#work-history", "aunque seguía en espera")
    end

    test "WK43 freed while the confirmation is open, confirming just starts", %{conn: conn} do
      %{id: id, legal: legal, photos: photos} = waiting!()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      start(view)
      close!(legal)
      close!(photos)

      confirm(view)
      assert state(id) == :in_progress
      refute has_element?(view, "#work-history", "aunque seguía en espera")
    end

    test "WK43 asks again when what it waits for changed since it asked", %{conn: conn} do
      %{id: id, legal: legal} = waiting!()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      start(view)

      plans = work!("Planos")
      update!(id, %{add_depends_on: [plans]})
      # also with the screen already refreshed, the dialog holds what was seen
      refresh(view)
      refute has_element?(view, "#work-dialog", "Planos")

      confirm(view)
      assert state(id) == :open
      assert has_element?(view, "#work-dialog", "Planos")

      assert has_element?(
               view,
               "#work-start-changed",
               "Aquello a lo que espera ha cambiado desde que te preguntamos. Revísalo otra vez."
             )

      close!(legal, :rejected)
      confirm(view)
      assert state(id) == :open
      assert has_element?(view, ~s(#work-dialog [data-work-state="rejected"]))

      confirm(view)
      assert state(id) == :in_progress
    end

    test "WK43 asks again when something hidden was added to what it showed", %{conn: conn} do
      %{id: id} = waiting!()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      start(view)
      refute has_element?(view, "#work-dialog", "Algo que no puedes ver")

      secret = work!("Zanzibar", %{area: "vault"})
      update!(id, %{add_depends_on: [secret]})

      confirm(view)
      assert state(id) == :open
      assert has_element?(view, "#work-dialog", "Algo que no puedes ver")
    end

    test "WK43 one blocked while the confirmation was open is not resumed", %{conn: conn} do
      %{id: id} = waiting!()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      start(view)

      update!(id, %{state: :in_progress})
      update!(id, %{state: :blocked, reason: "Falta el permiso"})

      confirm(view)
      assert state(id) == :blocked
      refute has_element?(view, "#work-dialog")
      assert has_element?(view, "#work-moved", "ha cambiado")
    end

    test "WK43 an old Start does not resume one that another started and blocked", %{conn: conn} do
      id = work!("Publicar", %{assignees: ["ana"]})
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      update!(id, %{state: :in_progress})
      update!(id, %{state: :blocked, reason: "Falta el permiso"})

      start(view)
      assert state(id) == :blocked
      refute has_element?(view, "#work-dialog")
      moved = "#work-moved[tabindex='-1'][phx-mounted*='focus']"
      assert has_element?(view, moved, "comprueba cómo está ahora")

      # the screen now shows it blocked, and Resume is what it was
      view |> element("#work-resume") |> render_click()
      assert state(id) == :in_progress
      refute has_element?(view, "#work-moved")
    end

    test "WK43 Start on one already started or closed says it changed, also forged", %{
      conn: conn
    } do
      for change <- [&update!(&1, %{state: :in_progress}), &close!/1] do
        id = work!("Publicar", %{assignees: ["ana"]})
        {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
        change.(id)
        before = get!(id)

        start(view)
        assert has_element?(view, "#work-moved", "comprueba cómo está ahora")
        assert get!(id) == before

        for event <- ["move", "start_confirm"] do
          render_click(view, event, %{"to" => "in_progress"})
          assert has_element?(view, "#work-moved")
          assert get!(id) == before
        end
      end

      id = work!("Publicar", %{assignees: ["ana"]})
      update!(id, %{state: :in_progress})
      update!(id, %{state: :blocked, reason: "Falta el permiso"})
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      render_click(view, "move", %{"to" => "in_progress"})
      assert state(id) == :blocked
    end

    test "WK43 any other action takes the notice of the change away", %{conn: conn} do
      actions = [
        &(&1 |> form("#work-note-form", note: %{text: "Visto."}) |> render_submit()),
        &(&1 |> element("#work-actions button", "Cerrar") |> render_click()),
        &render_submit(&1, "close", %{"close" => %{"outcome" => "done", "reason" => "Hecho"}})
      ]

      for action <- actions do
        id = work!("Publicar", %{assignees: ["ana"]})
        {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
        update!(id, %{state: :in_progress})
        start(view)
        assert has_element?(view, "#work-moved")

        action.(view)
        refute has_element?(view, "#work-moved")
      end
    end

    test "WK43 a refusal while the confirmation is open is said inside it", %{owner: owner} do
      %{id: id} = waiting!()
      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      start(view)

      d = deps()
      :ok = d.network_status.record(d.scope, :suspended)

      confirm(view)
      assert has_element?(view, "#work-dialog [role='alert']", "suspendida")
      assert state(id) == :open
    end

    test "WK43 a forged event is asked too and never raises", %{conn: conn} do
      %{id: id} = waiting!()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")

      for {event, params} <- [
            {"move", %{}},
            {"move", %{"to" => "nowhere-#{System.unique_integer()}"}},
            {"move", %{"to" => "blocked"}},
            {"move", %{"to" => ["in_progress"]}},
            {"dialog", %{"d" => "start"}},
            {"dialog", %{"d" => "nothing-#{System.unique_integer()}"}},
            {"dialog", %{}}
          ] do
        render_click(view, event, params)
        refute has_element?(view, "#work-dialog")
      end

      for event <- ["move", "start_confirm"] do
        render_click(view, event, %{"to" => "in_progress", "start_anyway" => "true"})
        assert state(id) == :open
        assert has_element?(view, "#work-start-confirm")
        view |> element("#work-start-cancel") |> render_click()
      end

      {:ok, list, _} = live(conn, "/n/estudio/work")
      render_click(list, "move", %{"to" => "in_progress"})
      render_click(list, "start_confirm", %{})
      assert has_element?(list, row(id))
    end

    test "WK43 the holder of the role of a waiting work is asked too", %{
      conn: conn,
      owner: owner
    } do
      id = role_work!()
      legal = work!("Textos legales")
      update!(id, %{add_depends_on: [legal]})

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      render_click(view, "move", %{"to" => "in_progress"})
      assert state(id) == :open
      assert has_element?(view, "#work-dialog", "Textos legales")

      confirm(view)
      assert %{state: :in_progress, assignees: ["ana"]} = get!(id)

      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-history", "aunque seguía en espera")
    end

    defp role_work! do
      {:ok, created} =
        Propose.run(deps(), "marta", %{
          request_id: req(),
          area: "projects",
          name: "Obras",
          phases: [
            %{
              name: "Visit",
              responsible: %{role: "role:site-manager"},
              closes: "c",
              work_title: "Visit {case}"
            }
          ]
        })

      {:ok, _} =
        Decide.run(deps(), "marta", %{
          request_id: req(),
          ids: [created.version_id],
          action: :approve
        })

      {:ok, %{work_id: id}} =
        Start.run(deps(), "marta", %{request_id: req(), area: "projects", name: "Acme"})

      id
    end
  end

  describe "who may, and a suspended network (WK43, WK15)" do
    test "WK43 who may not change the work sees no button and a forged event asks nothing", %{
      conn: conn
    } do
      legal = work!("Textos legales")
      id = work!("De marta", %{assignees: ["marta"], depends_on: [legal]})

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-waits")
      refute has_element?(view, "#work-actions button")

      render_click(view, "move", %{"to" => "in_progress"})
      render_click(view, "start_confirm", %{})
      refute has_element?(view, "#work-dialog")
      assert state(id) == :open
    end

    test "WK43 a suspended network is read only", %{owner: owner} do
      %{id: id} = waiting!()

      {:ok, _} =
        Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
          actor: Tejente.Shared.Actor.system(),
          id: "estudio"
        })

      # what the core learns from the event of the suspension
      d = deps()
      :ok = d.network_status.record(d.scope, :suspended)

      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-waits", "Textos legales")
      refute has_element?(view, "#work-actions button")

      render_click(view, "move", %{"to" => "in_progress"})
      render_click(view, "start_confirm", %{})
      refute has_element?(view, "#work-dialog")
      assert state(id) == :open
    end
  end

  describe "the history (WK44)" do
    test "WK44 says in words what was added and taken off, with the reason", %{conn: conn} do
      legal = work!("Textos legales")
      id = work!("Publicar")
      update!(id, %{add_depends_on: [legal], reason: "Faltan textos"})
      update!(id, %{remove_depends_on: [legal], reason: "Ya no hacen falta"})
      other = work!("Fotos de obra")
      update!(id, %{add_depends_on: [other]})

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      history = html_of(view, "#work-history")
      short = legal |> String.replace_prefix("work_", "") |> String.slice(0, 8)
      assert history =~ "Ahora espera a #{short}"
      assert history =~ "Ya no espera a #{short}"
      assert history =~ "Ahora espera a «Fotos de obra»"
      assert history =~ "Faltan textos"
      assert history =~ "Ya no hacen falta"
      refute history =~ ">Cambio<"
    end
  end

  describe "refreshing (WK45)" do
    test "WK45 the page follows a dependency of another area added, ended and taken off", %{
      owner: owner
    } do
      id = work!("Publicar")
      {:ok, view, _} = live(owner, "/n/estudio/work/#{id}")
      secret = work!("Zanzibar", %{area: "vault"})

      update!(id, %{add_depends_on: [secret]})
      refresh(view)
      assert has_element?(view, ~s(#work-waits [data-work-state="open"]))

      close!(secret)
      refresh(view)
      assert has_element?(view, ~s(#work-waits [data-work-state="done"]))
      refute has_element?(view, "[data-work-waiting]")

      update!(id, %{remove_depends_on: [secret]})
      refresh(view)
      refute has_element?(view, "#work-waits")
    end

    test "WK45 a burst of notices reads the screen once", %{conn: conn} do
      %{id: id} = waiting!()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      count_queries_of(view.pid)

      one = queries_after(view, 1)
      assert one > 0
      assert queries_after(view, 25) == one
    end
  end

  describe "the reads of the list and the board (WK46)" do
    test "WK46 do not grow with the works that wait", %{conn: conn} do
      secret = work!("Zanzibar", %{area: "vault"})
      base = work!("Base")
      add = fn n -> work!("Encima #{n}", %{depends_on: [base, secret]}) end
      for n <- 1..2, do: add.(n)

      views =
        for path <- ["/n/estudio/work", "/n/estudio/work?vista=tablero"] do
          {:ok, view, _} = live(conn, path)
          count_queries_of(view.pid)
          view
        end

      few = Enum.map(views, &queries_after(&1, 1))
      for n <- 3..15, do: add.(n)
      assert Enum.map(views, &queries_after(&1, 1)) == few
    end
  end

  describe "layout, keyboard and languages (WK47)" do
    test "WK47 the confirmation takes the focus, keeps it and gives it back", %{conn: conn} do
      %{id: id} = waiting!()
      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      start(view)

      assert has_element?(view, "#work-start-cancel[phx-mounted*='focus']")
      assert has_element?(view, "#work-dialog [phx-hook='Phoenix.FocusWrap']")
      assert has_element?(view, "#work-dialog[phx-remove*='#work-start']")

      confirm(view)
      assert has_element?(view, "#work-done[tabindex='-1'][phx-mounted*='focus']", "Hecho")
    end

    test "WK47 a link of a dependency is as tall as a finger on a phone, and titles wrap" do
      css = File.read!(Path.expand("../../../assets/css/app.css", __DIR__))
      assert css =~ ~r/\.cj-w-tl li \{[^}]*overflow-wrap: anywhere;/
      assert css =~ ~r/#work-stuck \{[^}]*overflow-wrap: anywhere;/
      assert css =~ ~r/\.cj-w-dep \{[^}]*min-width: 0;[^}]*overflow-wrap: anywhere;/

      assert css =~
               ~r/\.cj a\.cj-w-dep \{ display: flex; align-items: center; min-height: 44px; \}/
    end

    test "WK47 in English", %{conn: conn} do
      previous = Application.get_env(:tejente_web, :default_locale)
      on_exit(fn -> Application.put_env(:tejente_web, :default_locale, previous) end)
      Application.put_env(:tejente_web, :default_locale, "en")

      %{id: id, legal: legal} = waiting!()
      secret = work!("Zanzibar", %{area: "vault"})
      update!(id, %{add_depends_on: [secret]})
      close!(legal, :rejected)

      {:ok, list, _} = live(conn, "/n/estudio/work")
      assert has_element?(list, mark(id), "Waiting")

      {:ok, view, _} = live(conn, "/n/estudio/work/#{id}")
      assert has_element?(view, "#work-waits h2", "Waits for")
      assert has_element?(view, "#work-waits", "Something you cannot see")
      assert has_element?(view, "#work-stuck", "Works that will not be done: “Textos legales”.")
      assert has_element?(view, "#work-stuck", "Somebody has to decide")
      assert has_element?(view, "#work-stuck", "To take it off or change it, ask your agent.")
      assert has_element?(view, "#work-history", "Now waits for")
      start(view)
      assert has_element?(view, "#work-dialog", "Start a work that waits?")
      assert has_element?(view, "#work-start-confirm", "Start anyway")

      update!(id, %{remove_depends_on: [legal]})
      confirm(view)
      confirm(view)
      assert has_element?(view, "#work-history", "though it still waited")

      {:ok, view, _} = live(conn, "/n/estudio/work/#{legal}")
      refute has_element?(view, "#work-dependents")
    end
  end

  # The queries of the screen after `notices` waiting messages.
  defp queries_after(view, notices) do
    :sys.suspend(view.pid)
    for _ <- 1..notices, do: refresh(view)
    :sys.resume(view.pid)
    render(view)
    drain(view.pid, 0)
  end

  defp drain(screen, n) do
    receive do
      {:query_of, ^screen} -> drain(screen, n + 1)
    after
      0 -> n
    end
  end

  defp count_queries_of(screen) do
    test = self()
    event = Tejente.Knowledge.Shared.Infrastructure.Repo.config()[:telemetry_prefix] ++ [:query]
    id = "work-waiting-#{inspect(screen)}"

    :telemetry.attach(
      id,
      event,
      fn _event, _measures, _meta, _config ->
        if self() == screen, do: send(test, {:query_of, screen})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end
end
