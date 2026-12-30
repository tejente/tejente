defmodule TejenteWeb.AskLiveTest do
  # WB7: Explorar, the question box (mock-ups Preguntar and PreguntarMovil).
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Networks.Application.SuspendNetwork
  alias TejenteWeb.Test.WebHelpers

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."

  setup %{conn: conn} do
    ctx = WebHelpers.network_with_members(conn, "estudio")
    WebHelpers.propose("estudio", "marta", "projects", @wool)
    Map.put(ctx, :conn, ctx.conn)
  end

  defp ask(view, question),
    do: view |> form("#ask-form", ask: %{question: question}) |> render_submit()

  test "WB7 an answered question shows each claim with its strip and a link to its page", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, ~p"/n/estudio/explore")
    html = ask(view, "How much mineral wool in zone B facades?")

    assert html =~ @wool
    assert html =~ "activa"
    assert html =~ "Responde"
    assert html =~ "Partner"
    assert html =~ "drive://seed"
    assert html =~ "Abrir ficha"
    refute html =~ "la red aún no lo sabe"
  end

  test "WB7 an unanswered question says so and registers the gap once", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/n/estudio/explore")
    html = ask(view, "What is the parking policy of the office?")

    assert html =~ "Esto la red aún no lo sabe"
    assert has_element?(view, "#report-gap", "Avisar a quien responde")

    view |> element("#report-gap") |> render_click()
    assert render(view) =~ "Hueco registrado"
    assert render(view) =~ "lo ha preguntado 1 persona"

    # a second click is the same request: it does not count twice
    render_click(view, "report_gap", %{})
    assert render(view) =~ "1 persona"
    refute has_element?(view, "#report-gap")
    assert render(view) =~ "lo ha preguntado 1 persona"
  end

  test "WB7 the same question from another person joins the gap", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/n/estudio/explore")
    ask(view, "What is the parking policy of the office?")
    view |> element("#report-gap") |> render_click()

    {conn2, luis} = log_in(build_conn())
    TejenteWeb.Test.McpHelpers.add_member("estudio", luis, "luis", [])
    {:ok, other, _} = live(conn2, ~p"/n/estudio/explore")
    ask(other, "What is the parking policy of the office?")
    other |> element("#report-gap") |> render_click()
    assert render(other) =~ "lo han preguntado 2 personas"
  end

  test "WB7 a claim the member cannot see is never shown", %{conn: conn} do
    WebHelpers.propose(
      "estudio",
      "marta",
      "projects",
      "The partners salary band is secret.",
      %{
        visibility: "role:partner"
      }
    )

    {:ok, view, _} = live(conn, ~p"/n/estudio/explore")
    ask(view, "partners salary band")
    refute has_element?(view, "#answer", "is secret")
  end

  test "WB7 a blank question asks for one and a suspended network cannot register gaps", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, ~p"/n/estudio/explore")
    assert ask(view, "   ") =~ "Escribe una pregunta"

    {:ok, _} = SuspendNetwork.run(%{actor: Tejente.Shared.Actor.system(), id: "estudio"})
    {:ok, view, _} = live(conn, ~p"/n/estudio/explore")
    ask(view, "What is the parking policy of the office?")
    assert has_element?(view, "#report-gap[disabled]")
  end

  test "WB7 suggests what people ask", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/n/estudio/explore")
    ask(view, "What is the parking policy of the office?")
    view |> element("#report-gap") |> render_click()
    {:ok, _view, html} = live(conn, ~p"/n/estudio/explore")
    assert html =~ "También se pregunta"
    assert html =~ "parking policy"
  end

  test "VF2 the question is in the address and tabs count what was found", %{conn: conn} do
    {:ok, _} =
      Tejente.Knowledge.Work.Application.Create.run(WebHelpers.deps("estudio"), "marta", %{
        request_id: "explore-work-1",
        area: "projects",
        title: "Order the mineral wool"
      })

    {:ok, view, _} = live(conn, "/n/estudio/explore")
    ask(view, "How much mineral wool in zone B facades?")

    assert_patch(view)
    assert has_element?(view, "#tab-claims[aria-selected=true]", "Fichas · 1")
    assert has_element?(view, "#tab-documents", "Documentos · 0")
    assert has_element?(view, "#tab-works", "Trabajo · 1")

    view |> element("#tab-works") |> render_click()
    assert has_element?(view, "#tab-works[aria-selected=true]")
    assert has_element?(view, "#answer", "Order the mineral wool")
    refute has_element?(view, "#answer [data-claim]")
  end

  test "PF37 a question without a word that carries it still names the work of the claim found",
       %{
         conn: conn
       } do
    d = WebHelpers.deps("estudio")

    %{claim_id: claim} =
      WebHelpers.propose("estudio", "marta", "projects", "El ERP va los lunes.")

    {:ok, _} =
      Tejente.Knowledge.Work.Application.Create.run(d, "marta", %{
        request_id: "explore-work-erp",
        area: "projects",
        title: "Order the mineral wool",
        links: [%{type: :claim, id: claim}]
      })

    {:ok, view, _} = live(conn, "/n/estudio/explore")
    ask(view, "El ERP va")
    view |> element("#tab-works") |> render_click()

    assert has_element?(view, "#answer", "Order the mineral wool")
  end

  test "VF2 opening a question's address again does not ask it twice", %{conn: conn} do
    q = "How much mineral wool in zone B facades?"
    d = WebHelpers.deps("estudio")
    asked = fn -> d.usage.list(d.scope, %{}) |> Enum.count(&(&1.question == q)) end

    {:ok, view, _} = live(conn, "/n/estudio/explore")
    ask(view, q)
    assert asked.() == 1

    view |> element("#tab-documents") |> render_click()
    {:ok, again, html} = live(conn, "/n/estudio/explore?" <> URI.encode_query(q: q))
    assert html =~ @wool
    assert has_element?(again, "#tab-claims", "Fichas · 1")
    assert asked.() == 1
  end

  test "VF2 it leads to the list of every claim", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/explore")
    assert has_element?(view, ~s(a[href="/n/estudio/claims"]), "Ver todas las fichas")
  end
end
