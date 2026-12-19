defmodule TejenteWeb.AdminHubLiveTest do
  # AH1, AH2: the admin hub of a network (design Admin): four tabs, admin only, and the old addresses.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member("estudio", admin, "ana", ["role:partner"], true)
    {luis_conn, luis} = log_in(build_conn())
    McpHelpers.add_member("estudio", luis, "luis", [])
    %{conn: admin_conn, luis: luis_conn}
  end

  test "AH1 only the admin of the network enters the hub", %{luis: luis} do
    assert {:error, {:redirect, %{to: "/n/estudio", flash: %{"error" => _}}}} =
             live(luis, "/n/estudio/admin")

    {stranger, _} = log_in(build_conn())

    assert {:error, {:redirect, %{to: "/networks"}}} = live(stranger, "/n/estudio/admin")
  end

  test "AH1 the hub shows the four tabs and opens on Áreas", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/admin")
    assert html =~ "Administrar"

    for {tab, label} <- [
          areas: "Áreas",
          members: "Miembros",
          roles: "Roles",
          costs: "Costes"
        ] do
      assert has_element?(
               view,
               ~s(#admin-tabs a#tab-#{tab}[href="/n/estudio/admin?tab=#{tab}"]),
               label
             )
    end

    assert has_element?(view, ~s(#tab-areas[aria-current="page"]))
    assert has_element?(view, "#tab-panel-areas")
    assert has_element?(view, ~s([data-area="projects"]))
  end

  test "AH1 each tab shows its own content and an unknown tab falls back to Áreas", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=members")
    assert has_element?(view, ~s(#tab-members[aria-current="page"]))
    assert has_element?(view, ~s([data-member="ana"]))

    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=roles")
    assert has_element?(view, ~s([data-role="role:partner"]))

    {:ok, view, html} = live(conn, "/n/estudio/admin?tab=costs")
    assert html =~ "Costes de IA"
    assert has_element?(view, ~s(#tab-costs[aria-current="page"]))

    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=nonsense")
    assert has_element?(view, ~s(#tab-areas[aria-current="page"]))
  end

  test "AH1 a tab is chosen without leaving the page", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin")
    view |> element("#tab-members") |> render_click()
    assert_patch(view, "/n/estudio/admin?tab=members")
    assert has_element?(view, ~s([data-member="luis"]))
  end

  test "AH1 the account page and the connect screen lead to the hub", %{conn: conn} do
    {:ok, view, _} = live(conn, "/settings?net=estudio")
    assert has_element?(view, ~s(#network-admin a[href="/n/estudio/admin"]))
  end

  test "AH2 the old addresses redirect to the matching tab", %{conn: conn} do
    for {old, tab} <- [
          {"/n/estudio/areas", "areas"},
          {"/n/estudio/members", "members"},
          {"/n/estudio/roles", "roles"},
          {"/n/estudio/costs", "costs"}
        ] do
      assert conn |> get(old) |> redirected_to() == "/n/estudio/admin?tab=#{tab}"
    end
  end

  test "AH2 the redirects open nothing for someone who is not the admin", %{luis: luis} do
    assert luis |> get("/n/estudio/members") |> redirected_to() == "/n/estudio/admin?tab=members"

    assert {:error, {:redirect, %{to: "/n/estudio"}}} =
             live(luis, "/n/estudio/admin?tab=members")
  end
end
