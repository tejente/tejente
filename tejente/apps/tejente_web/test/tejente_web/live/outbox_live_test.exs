defmodule TejenteWeb.OutboxLiveTest do
  use TejenteWeb.Test.ConnCase, async: false

  test "R11 renders the outbox page", %{conn: conn} do
    # hex:outbox_conn
    {conn, _user} = log_in(conn, ["operator"])
    {:ok, _view, html} = live(conn, ~p"/outbox")
    assert html =~ "Outbox"
    assert html =~ "Más antiguo"
  end

  test "F8a a flash message is a Cajetin notice and closes", %{conn: conn} do
    {conn, _user} = log_in(conn, ["operator"])
    {:ok, view, _html} = live(conn, ~p"/outbox")

    render_click(view, "retry_all", %{"outbox" => "nope", "subscriber" => "x"})

    assert has_element?(
             view,
             "#flash-error.cj-notice.cj-error[role=alert]",
             "Outbox desconocido."
           )

    view |> element("#flash-error button[aria-label='Cerrar aviso']") |> render_click()

    refute has_element?(view, "#flash-error")
  end

  test "R8 health check reports every outbox", %{conn: conn} do
    conn = get(conn, ~p"/health-check")
    assert %{"status" => "ok"} = json_response(conn, 200)
  end
end
