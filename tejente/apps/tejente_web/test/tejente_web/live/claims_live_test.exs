defmodule TejenteWeb.ClaimsLiveTest do
  # VF3: every claim of the network, in a list.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.WebHelpers

  @wool "Ventilated facades use 8 cm of mineral wool."
  @anchors "Anchors are stainless steel."

  setup %{conn: conn} do
    ctx = WebHelpers.network_with_members(conn, "estudio")
    %{claim_id: wool} = WebHelpers.propose("estudio", "marta", "projects", @wool)
    %{claim_id: anchors} = WebHelpers.propose("estudio", "marta", "projects", @anchors)
    Map.merge(ctx, %{wool: wool, anchors: anchors})
  end

  test "VF3 lists what the member can see with its count, and no hidden one", %{conn: conn} do
    WebHelpers.propose("estudio", "marta", "projects", "Secret partner pay.", %{
      visibility: "role:partner"
    })

    {:ok, view, html} = live(conn, "/n/estudio/claims")

    assert has_element?(view, "#claims-count", "2 fichas")
    assert html =~ @wool
    refute html =~ "Secret partner pay"
    assert has_element?(view, ~s(a#nav-explore[aria-current="page"]))
  end

  test "VF3 keywords and filters are chips that can be removed", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/claims")

    view |> form("#claims-filters", f: %{q: "anchors", area: "projects"}) |> render_change()
    assert_patch(view, "/n/estudio/claims?area=projects&q=anchors")
    assert has_element?(view, "#claims-count", "1 ficha")
    assert has_element?(view, "#claims-count a[aria-label='Quitar el filtro «anchors»']")

    view |> element("#claims-count a", "Quitar filtros") |> render_click()
    assert_patch(view, "/n/estudio/claims")
    assert has_element?(view, "#claims-count", "2 fichas")
  end

  test "VF3 a row opens with its strip and lets me follow or open the claim", %{
    conn: conn,
    wool: wool
  } do
    {:ok, view, _} = live(conn, "/n/estudio/claims")
    refute has_element?(view, "#row-#{wool} a")

    view |> element("#row-#{wool} button.cj-list-summary") |> render_click()
    assert has_element?(view, "#row-#{wool}", "drive://seed")
    assert has_element?(view, "#row-#{wool}", "Todavía no ha respondido ninguna pregunta")
    assert has_element?(view, ~s(#row-#{wool} a[href="/n/estudio/claims/#{wool}"]), "Abrir ficha")

    view |> element("#follow-#{wool}") |> render_click()
    assert has_element?(view, "#follow-#{wool}", "Siguiendo ✓")
    view |> element("#follow-#{wool}") |> render_click()
    assert has_element?(view, "#follow-#{wool}", "Seguir")
  end

  test "VF3 pages of 20 and the four orders", %{conn: conn} do
    for i <- 1..20, do: WebHelpers.propose("estudio", "marta", "projects", "Rule number #{i}.")

    {:ok, view, html} = live(conn, "/n/estudio/claims")
    assert html =~ "Mostrando 20 de 22"
    view |> element("#claims-more") |> render_click()
    assert render(view) =~ "Mostrando 22 de 22"

    for order <- ~w(caducan usadas texto) do
      {:ok, view, _} = live(conn, "/n/estudio/claims?orden=#{order}")
      assert has_element?(view, "#claims-count", "22 fichas")
    end

    {:ok, _view, html} = live(conn, "/n/estudio/claims?orden=texto")
    [first | _] = Regex.scan(~r/class="cj-pending-text">([^<]+)</, html, capture: :all_but_first)
    assert first == [@anchors]
  end

  test "VF3 an empty search says where to ask instead", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/claims?q=nothing")

    assert html =~ "Ninguna ficha tiene esas palabras"
    assert has_element?(view, ~s(a[href="/n/estudio/explore"]))
  end
end
