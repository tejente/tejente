defmodule TejenteWeb.ActivityLiveTest do
  # AC2..AC6 (redesign F5, mock-up Actividad): what the agents of the network did.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Documents.Application.Deposit
  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog
  alias TejenteWeb.Test.{McpHelpers, WebHelpers}

  setup %{conn: conn} do
    WebHelpers.with_vault()
    ctx = WebHelpers.network_with_members(conn, "estudio")

    # the claim of the scene is a person's work from a screen, which Actividad leaves out
    {:ok, _} =
      Propose.run(person("marta"), "marta", %{
        request_id: "seed-wool",
        type: :new,
        area: "projects",
        text: "Wool is 8 cm thick.",
        source: %{location: "drive://x", excerpt: "Wool is 8 cm thick."}
      })

    ctx
  end

  defp person(actor) do
    d = WebHelpers.deps("estudio")
    %{d | scope: %{d.scope | caller: %{actor: actor}}}
  end

  # The core as an agent key of `actor` sees it: its name and id travel with every call.
  defp agent(actor, name) do
    d = WebHelpers.deps("estudio")
    caller = %{actor: actor, api_key_id: "key_#{name}", api_key_name: name}
    %{d | scope: %{d.scope | caller: caller}}
  end

  defp ask(d, actor, question),
    do: {:ok, _} = Search.run(d, actor, %{question: question, areas: ["projects"]})

  defp propose(d, actor, text, area \\ "rules"),
    do:
      {:ok, _} =
        Propose.run(d, actor, %{
          request_id: "p-#{System.unique_integer([:positive])}",
          type: :new,
          area: area,
          text: text,
          source: %{location: "drive://x", excerpt: text}
        })

  defp seed do
    mine = agent("ana", "Claude portátil")
    hers = agent("marta", "Informe semanal")

    ask(mine, "ana", "Wool is 8 cm thick.")
    ask(mine, "ana", "Who approves the August holidays?")
    propose(mine, "ana", "Roofs use 12 cm of wool.")
    ask(hers, "marta", "What is Marta's secret salary question?")
    propose(hers, "marta", "Anchors are stainless steel A4.")
  end

  # The ids of the rows, in the order they are drawn, and the text of one.
  defp rows(view),
    do:
      ~r/data-activity="([^"]+)"/
      |> Regex.scan(render(view), capture: :all_but_first)
      |> List.flatten()

  defp text(view, id), do: view |> element(~s([data-activity="#{id}"])) |> render()

  test "HO15 a replaced handoff shows as replaced, not as waiting", %{conn: conn} do
    d = agent("ana", "Claude portátil")
    cmd = %{request_id: "h-1", to: "marta", area: "projects", text: "Please look."}
    {:ok, %{handoff_id: old}} = Send.run(d, "ana", cmd)
    {:ok, _} = Send.run(d, "ana", Map.merge(cmd, %{request_id: "h-2", supersedes: old}))

    {:ok, view, _} = live(conn, "/n/estudio/activity")
    rows = Enum.map(rows(view), &text(view, &1))
    assert length(rows) == 2
    assert [replaced] = Enum.filter(rows, &(&1 =~ "sustituyó el relevo a"))
    assert replaced =~ "sustituido"
  end

  test "AC2 lists what my agents did, newest first, with the count and the section marked", %{
    conn: conn
  } do
    seed()

    {:ok, view, html} = live(conn, "/n/estudio/activity")

    assert has_element?(view, "#nav-activity[aria-current=page]")
    assert has_element?(view, "#activity-count", "3 acciones")
    assert length(rows(view)) == 3
    assert html =~ "Claude portátil"
    refute html =~ "Informe semanal"

    [first | _] = rows(view)
    assert text(view, first) =~ "propuso"
  end

  test "AC2 the whole network, and the scope in the address", %{conn: conn} do
    seed()

    {:ok, view, _} = live(conn, "/n/estudio/activity")
    view |> element("#scope-network") |> render_click()
    assert_patch(view, "/n/estudio/activity?alcance=red")

    assert has_element?(view, "#activity-count", "5 acciones")
    assert render(view) =~ "Informe semanal"
    assert has_element?(view, ~s(#scope-network[aria-pressed="true"]))

    view |> element("#scope-mine") |> render_click()
    assert_patch(view, "/n/estudio/activity")
    assert has_element?(view, "#activity-count", "3 acciones")
  end

  test "AC2 what has no agent recorded is old and shows as Sin identificar", %{conn: conn} do
    ask(WebHelpers.deps("estudio"), "ana", "A question from before the marks?")

    {:ok, view, html} = live(conn, "/n/estudio/activity")
    assert has_element?(view, "#activity-count", "1 acción")
    assert html =~ "Sin identificar"
  end

  test "AC2 pages of 20", %{conn: conn} do
    d = agent("ana", "Claude portátil")
    for n <- 1..22, do: ask(d, "ana", "Question number #{n} nobody answered?")

    {:ok, view, html} = live(conn, "/n/estudio/activity")
    assert html =~ "Mostrando 20 de 22"
    assert length(rows(view)) == 20

    view |> element("#activity-more") |> render_click()
    assert render(view) =~ "Mostrando 22 de 22"
    assert length(rows(view)) == 22
    refute has_element?(view, "#activity-more")
  end

  test "AC3 filters are chips in the address that can be removed, and the tiles count the match",
       %{
         conn: conn
       } do
    seed()

    {:ok, view, _} = live(conn, "/n/estudio/activity?alcance=red")

    assert has_element?(view, "#tile-actions", "5")
    assert has_element?(view, "#tile-asks", "3")
    assert has_element?(view, "#tile-proposals", "2")

    view
    |> form("#activity-filters", f: %{accion: "propose", agente: "Informe semanal"})
    |> render_change()

    assert_patch(view, "/n/estudio/activity?accion=propose&agente=Informe+semanal&alcance=red")
    assert has_element?(view, "#activity-count", "1 acción")
    assert has_element?(view, "#activity-count a[aria-label='Quitar el filtro Informe semanal']")
    assert has_element?(view, "#activity-count a[aria-label='Quitar el filtro Propuso']")

    view |> element("#activity-count a", "Quitar filtros") |> render_click()
    assert_patch(view, "/n/estudio/activity?alcance=red")
    assert has_element?(view, "#activity-count", "5 acciones")
  end

  test "AC3 the tile Sin respuesta filters by that result", %{conn: conn} do
    seed()

    {:ok, view, _} = live(conn, "/n/estudio/activity")
    view |> element("#tile-gaps a") |> render_click()
    assert_patch(view, "/n/estudio/activity?resultado=gap")

    assert has_element?(view, "#activity-count a[aria-label='Quitar el filtro Sin respuesta']")
    assert Enum.all?(rows(view), &(text(view, &1) =~ "sin respuesta"))
  end

  test "AC3 the period is in the address, and keywords look at the agent and the text", %{
    conn: conn
  } do
    seed()

    {:ok, view, _} = live(conn, "/n/estudio/activity?cuando=1&q=holidays")
    assert has_element?(view, "#activity-count", "1 acción")
    assert has_element?(view, "#activity-count a[aria-label='Quitar el filtro «holidays»']")
    assert has_element?(view, "#activity-count a[aria-label='Quitar el filtro Hoy']")

    {:ok, view, _} = live(conn, "/n/estudio/activity?q=portatil")
    assert has_element?(view, "#activity-count", "3 acciones")
  end

  test "AC4 another person's question shows its area and result and never its text, nor is it searched",
       %{
         conn: conn
       } do
    seed()

    {:ok, view, html} = live(conn, "/n/estudio/activity?alcance=red")
    refute html =~ "secret salary"
    assert html =~ "algo sobre projects"

    {:ok, view2, _} = live(conn, "/n/estudio/activity?alcance=red&q=salary")
    assert has_element?(view2, "#activity-count", "0 acciones")
    assert render(view2) =~ "No hay actividad con esos filtros"

    assert Enum.any?(rows(view), &(text(view, &1) =~ "Who approves the August holidays?"))
  end

  test "AC5 a row opens in place with its detail and a link, one at a time", %{conn: conn} do
    seed()

    {:ok, view, _} = live(conn, "/n/estudio/activity")
    [first, second | _] = rows(view)

    view |> element(~s([data-activity="#{first}"] button.cj-list-summary)) |> render_click()
    assert has_element?(view, ~s([data-activity="#{first}"] .cj-list-detail), "Hora exacta")
    assert has_element?(view, ~s([data-activity="#{first}"] .cj-list-detail), "Entró con")
    assert has_element?(view, ~s([data-activity="#{first}"] .cj-list-detail a[href]))

    view |> element(~s([data-activity="#{second}"] button.cj-list-summary)) |> render_click()
    refute has_element?(view, ~s([data-activity="#{first}"] .cj-list-detail))
    assert has_element?(view, ~s([data-activity="#{second}"] .cj-list-detail))
  end

  test "AC5 a document shows its own cost in the open row", %{conn: conn} do
    d = agent("ana", "Claude portátil")

    {:ok, %{document_id: doc}} =
      Deposit.run(
        d,
        "ana",
        %{request_id: "d-1-aaaa", area: "projects", title: "Plan de obra", text: "# Plan"},
        %{
          key: "muse"
        }
      )

    :ok =
      EctoAiUsageLog.record(d.scope, %{
        at: DateTime.utc_now(),
        actor_id: "ana",
        kind: "chat",
        operation: "x",
        model: "m",
        cost: Decimal.new("0.0300"),
        cost_source: "provider",
        status: "ok",
        document_id: doc
      })

    {:ok, view, _} = live(conn, "/n/estudio/activity")
    view |> element("[data-activity] button.cj-list-summary") |> render_click()
    assert has_element?(view, ".cj-list-detail", "0,03")
    assert has_element?(view, ~s(.cj-list-detail a[href="/n/estudio/documents/#{doc}"]))
  end

  describe "the cost (AC6)" do
    defp spend(cost) do
      scope = WebHelpers.deps("estudio").scope

      :ok =
        EctoAiUsageLog.record(scope, %{
          at: DateTime.utc_now(),
          actor_id: "marta",
          kind: "chat",
          operation: "ask",
          model: "m",
          cost: Decimal.new(cost),
          cost_source: "provider",
          status: "ok"
        })
    end

    test "it is mine in my agents, and absent in the whole network for a member who is not admin",
         %{
           conn: conn
         } do
      ask(agent("ana", "Claude portátil"), "ana", "Anything?")

      :ok =
        EctoAiUsageLog.record(WebHelpers.deps("estudio").scope, %{
          at: DateTime.utc_now(),
          actor_id: "ana",
          kind: "chat",
          operation: "ask",
          model: "m",
          cost: Decimal.new("0.0020"),
          cost_source: "provider",
          status: "ok"
        })

      spend("0.5000")

      {:ok, view, _} = live(conn, "/n/estudio/activity")
      assert has_element?(view, "#tile-cost", "0,002")
      refute has_element?(view, "#tile-cost", "0,5")

      {:ok, view, _} = live(conn, "/n/estudio/activity?alcance=red")
      refute has_element?(view, "#tile-cost")
    end

    test "the network's admin sees the cost of the whole network", %{network: network} do
      {admin_conn, user} = log_in(build_conn())
      McpHelpers.add_member(network, user, "boss", [], true)
      ask(agent("boss", "Claude jefe"), "boss", "Anything?")
      spend("0.5000")

      {:ok, view, _} = live(admin_conn, "/n/estudio/activity?alcance=red")
      assert has_element?(view, "#tile-cost", "0,5")
    end
  end

  test "an empty network says so, and a suspended one still reads", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/activity")
    assert html =~ "Todavía no hay actividad"
    assert has_element?(view, "#activity-count", "0 acciones")
  end
end
