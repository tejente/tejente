defmodule TejenteWeb.ShellLiveTest do
  # UX1: the network home is the grid menu (UX3) and the header leads back to it (UX4), with the
  # language dropdown (UX5).
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey
  alias Tejente.Accounts.Users.Application.Roles
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Documents.Application.Deposit
  alias Tejente.Knowledge.Work.Application.Create
  alias TejenteWeb.{ApiKeyProfiles, Composition}
  alias TejenteWeb.Test.{McpHelpers, WebHelpers}

  @your_day ~w(today decide connect activity)
  @knows ~w(claims documents work cases skills entities pointers secrets contribute)
  @admin ~w(admin settings)

  setup %{conn: conn} do
    WebHelpers.network_with_members(conn, "estudio")
  end

  defp tiles(html),
    do: Regex.scan(~r/id="tile-([a-z]+)"/, html, capture: :all_but_first) |> List.flatten()

  defp admin_conn do
    {conn, user} = log_in(build_conn())
    McpHelpers.add_member("estudio", user, "rosa", [], true)
    conn
  end

  # What every user holds implicitly, without `permissions`, until the test ends.
  defp without(permissions) do
    previous = Application.get_env(:tejente_accounts, Tejente.Accounts.Authorization, [])

    Application.put_env(
      :tejente_accounts,
      Tejente.Accounts.Authorization,
      Keyword.put(previous, :implicit_permissions, Roles.implicit_permissions() -- permissions)
    )

    on_exit(fn ->
      Application.put_env(:tejente_accounts, Tejente.Accounts.Authorization, previous)
    end)
  end

  test "UX3 the network home is the grid menu: greeting, search and the groups in order", %{
    conn: conn
  } do
    {:ok, view, html} = live(conn, "/n/estudio")

    assert has_element?(view, "h1", "Hola, ana")
    assert has_element?(view, "#menu-summary", "0")
    assert has_element?(view, ~s(#menu-search input[placeholder="Pregunta lo que sabe la red"]))
    assert tiles(html) == @your_day ++ @knows

    assert Regex.scan(~r/<h2[^>]*>\s*([^<]+?)\s*<\/h2>/, html, capture: :all_but_first) ==
             [["Tu día"], ["Lo que sabe la red"]]

    assert :binary.match(html, ~s(id="menu-summary")) < :binary.match(html, ~s(id="menu-search"))
    assert :binary.match(html, ~s(id="menu-search")) < :binary.match(html, ~s(id="tile-today"))
    refute has_element?(view, "#group-admin")
  end

  test "UX3 each tile leads to its section and says what it is", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio")

    for {tile, path} <- [
          {"today", "/today"},
          {"decide", "/decide"},
          {"connect", "/connect"},
          {"activity", "/activity"},
          {"claims", "/claims"},
          {"documents", "/documents"},
          {"work", "/work"},
          {"cases", "/cases"},
          {"skills", "/skills"},
          {"entities", "/entities"},
          {"pointers", "/pointers"},
          {"secrets", "/secrets"},
          {"contribute", "/contribute"}
        ] do
      assert has_element?(view, ~s(a#tile-#{tile}[href="/n/estudio#{path}"])), tile
      assert has_element?(view, ~s(#tile-#{tile} svg[aria-hidden="true"])), tile
    end

    assert has_element?(view, "#tile-today", "Lo que te espera hoy")
    assert has_element?(view, "#tile-claims", "Fichas")
  end

  test "UX3 Skills, Entidades and Punteros are not drawn without their capability", %{conn: conn} do
    without(~w(knowledge.skill.read knowledge.entity.read knowledge.pointer.read))
    {:ok, view, html} = live(conn, "/n/estudio")

    assert tiles(html) == @your_day ++ (@knows -- ~w(skills entities pointers))
    refute has_element?(view, "#tile-skills")
  end

  test "UX3 only a network admin sees the Administration group" do
    {:ok, view, html} = live(admin_conn(), "/n/estudio")

    assert tiles(html) == @your_day ++ @knows ++ @admin
    assert has_element?(view, "#group-admin h2", "Administración")
    assert has_element?(view, ~s(a#tile-admin[href="/n/estudio/admin"]), "Administrar la red")

    assert has_element?(
             view,
             ~s(a#tile-settings[href="/n/estudio/settings/network"]),
             "Ajustes de la red"
           )
  end

  test "UX3 Decidir, Documentos, Trabajo and Hoy show their counts", %{user: ana} do
    marta = WebHelpers.owner_conn("estudio", "marta")
    WebHelpers.propose("estudio", "ana", "rules", "Meetings end on time.")

    {:ok, _} =
      Create.run(WebHelpers.deps("estudio"), "marta", %{
        request_id: "shell-work-1",
        area: "projects",
        title: "Probar la web"
      })

    {:ok, view, _} = live(marta, "/n/estudio")
    assert has_element?(view, "#tile-decide .cj-count", "1")
    assert has_element?(view, "#tile-work .cj-count", "1")
    refute has_element?(view, "#tile-documents .cj-count")
    refute has_element?(view, "#tile-today .cj-count")
    refute has_element?(view, "#tile-decide", "Escala")
    assert has_element?(view, "#menu-summary", "1 elemento espera en Decidir")

    # «Today» counts what waits for the agents of the person
    {:ok, _} =
      CreateApiKey.run(%{
        id: Ecto.UUID.generate(),
        name: "claude-code",
        permissions: ApiKeyProfiles.for_scopes(["write", "decide"]),
        network: "estudio",
        actor: ana.actor,
        available_for_handoffs: true
      })

    {:ok, _} =
      Tejente.Knowledge.Handoffs.Application.Send.run(
        WebHelpers.deps("estudio"),
        "marta",
        %{request_id: "shell-hand-1", to: "ana", area: "projects", text: "Look.", agent: nil},
        %{key: "muse", key_id: "k-muse"}
      )

    {:ok, view, _} =
      live(
        build_conn() |> Plug.Test.init_test_session(%{"user_token" => ana.token}),
        "/n/estudio"
      )

    assert has_element?(view, "#tile-today .cj-count", "1")
    assert has_element?(view, "#menu-summary", "1 en Hoy")
    refute has_element?(view, "#tile-decide .cj-count")
  end

  test "UX3 the Documentos tile shows the documents that wait" do
    WebHelpers.with_vault()
    marta = WebHelpers.owner_conn("estudio", "marta")

    {:ok, _} =
      Deposit.run(
        Composition.scheduled_deps("estudio"),
        "ana",
        %{
          request_id: "shell-doc-1",
          area: "projects",
          title: "Plan",
          text: "# Plan",
          share_with: ["marta"]
        },
        %{key: "muse"}
      )

    {:ok, view, _} = live(marta, "/n/estudio")
    assert has_element?(view, "#tile-documents .cj-count", "1")
  end

  test "UX3 Decidir warns when something escalates within a day", %{conn: conn} do
    McpHelpers.create_network("urgente", [
      %{
        "id" => "projects",
        "owner" => "role:partner",
        "policy" => %{"level" => "open", "escalationDeadline" => "P1D"}
      }
    ])

    owner = create_user()
    McpHelpers.add_member("urgente", owner, "marta", ["role:partner"])
    %{claim_id: claim} = WebHelpers.propose("urgente", "marta", "projects", "Opens at 7:30.")

    {:ok, _} =
      Dispute.run(WebHelpers.deps("urgente"), "marta", %{
        request_id: "disp-urgent-1",
        id: claim,
        type: :doubtful,
        reason: "It opens at 8:00."
      })

    conn = Plug.Test.init_test_session(conn, %{"user_token" => owner.token})
    {:ok, view, _} = live(conn, "/n/urgente")
    assert has_element?(view, "#tile-decide", "! Escala en menos de un día")
  end

  test "UX3 the search box of the menu asks Explorar", %{conn: conn} do
    q = "What is the parking policy of the office?"
    d = WebHelpers.deps("estudio")
    asked = fn -> d.usage.list(d.scope, %{}) |> Enum.count(&(&1.question == q)) end

    {:ok, view, _} = live(conn, "/n/estudio")

    {:ok, explore, _} =
      view
      |> form("#menu-search", %{q: q})
      |> render_submit()
      |> follow_redirect(conn, "/n/estudio/explore?" <> URI.encode_query(q: q))

    assert has_element?(explore, ~s(#ask_question[value="#{q}"]))
    assert asked.() == 1
  end

  test "UX3 an empty search stays on the menu", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio")
    view |> form("#menu-search", %{q: "  "}) |> render_submit()
    assert has_element?(view, "#menu-search")
  end

  test "UX4 the header names the network and leads to the menu and the account", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio")

    assert has_element?(view, ~s(a#net-name[href="/networks?todas=1"]), "estudio")

    assert has_element?(
             view,
             ~s(a#nav-menu[href="/n/estudio"][aria-current="page"][aria-label="Ir al menú"])
           )

    assert has_element?(view, ~s(a#account[href="/settings?net=estudio"]))
    refute has_element?(view, "#net-section")
    refute has_element?(view, "nav.cj-nav")
  end

  test "UX4 every section shows the grid icon and its name, and no section bar", %{conn: conn} do
    admin = admin_conn()

    for {path, name} <- [
          {"/n/estudio/decide", "Decidir"},
          {"/n/estudio/today", "Hoy"},
          {"/n/estudio/connect", "Conectar"},
          {"/n/estudio/activity", "Actividad"},
          {"/n/estudio/explore", "Explorar"},
          {"/n/estudio/claims", "Fichas"},
          {"/n/estudio/documents", "Documentos"},
          {"/n/estudio/work", "Trabajo"},
          {"/n/estudio/cases", "Casos"},
          {"/n/estudio/skills", "Skills"},
          {"/n/estudio/entities", "Entidades"},
          {"/n/estudio/pointers", "Punteros"},
          {"/n/estudio/secrets", "Secretos"},
          {"/n/estudio/contribute", "Aportar"},
          {"/n/estudio/admin", "Administración"},
          {"/n/estudio/settings/network", "Administración"}
        ] do
      conn = if name == "Administración", do: admin, else: conn
      {:ok, view, _} = live(conn, path)
      assert has_element?(view, ~s(a#nav-menu[href="/n/estudio"])), path
      refute has_element?(view, "a#nav-menu[aria-current]"), path
      assert has_element?(view, "#net-section", name), path
      refute has_element?(view, "nav.cj-nav"), path
    end
  end

  test "UX4 the header of Decidir carries the pending count", %{conn: _conn} do
    marta = WebHelpers.owner_conn("estudio", "marta")
    WebHelpers.propose("estudio", "ana", "rules", "Meetings end on time.")

    {:ok, view, _} = live(marta, "/n/estudio/decide")
    assert has_element?(view, "h1", "Para decidir")
    assert has_element?(view, "#net-section .cj-count", "1")
  end

  test "UX5 the language dropdown lists the languages, with the current one checked", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/n/estudio/explore?q=wool")

    assert has_element?(view, ~s(button#lang-button[popovertarget="lang-menu"]), "Español")
    assert has_element?(view, "#lang-button", "Idioma")
    assert has_element?(view, ~s(#lang-menu button[value="en"]), "English")

    assert has_element?(
             view,
             ~s(#lang-menu button[value="es"][aria-current="true"]),
             "✓"
           )

    refute has_element?(view, ~s(#lang-menu button[value="en"]), "✓")
    assert has_element?(view, ~s(#lang-form[action="/language"][method="post"]))

    assert has_element?(
             view,
             ~s(#lang-form input[name="return_to"][value="/n/estudio/explore?q=wool"])
           )

    # a native popover: keyboard, Escape and a click outside come from the browser
    assert has_element?(view, ~s(#lang-menu[popover="auto"]))
  end

  test "UX5 choosing English then Spanish changes the page and comes back to the same path", %{
    conn: conn
  } do
    path = "/n/estudio/claims"

    for {code, title} <- [{"en", "Claims"}, {"es", "Fichas"}] do
      posted = post(conn, "/language", %{locale: code, return_to: path})
      assert redirected_to(posted) == path

      {:ok, view, html} = live(recycle(posted), path)
      assert has_element?(view, "#net-section", title)
      assert html =~ ~s(lang="#{code}")
    end
  end

  test "UX1 Decidir answers at /decide and the old inbox address leads there", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/decide")
    assert has_element?(view, "h1", "Para decidir")

    assert conn |> get("/n/estudio/inbox") |> redirected_to() == "/n/estudio/decide"
  end

  test "ON19 a network in onboarding sends its admin from the menu to the welcome" do
    McpHelpers.create_network("nueva", McpHelpers.areas(), onboarding: :pending)
    {conn, user} = log_in(build_conn())
    McpHelpers.add_member("nueva", user, "rosa", [], true)

    assert {:error, {:live_redirect, %{to: "/n/nueva/welcome"}}} = live(conn, "/n/nueva")
    # only the address itself: with a query it stays, as ON19 says
    assert {:ok, _, _} = live(conn, "/n/nueva?tipo=propuestas")
  end

  test "UX3 Explorar has no row of other sections, and keeps the list of every claim", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/n/estudio/explore")
    refute has_element?(view, "#also")
    assert has_element?(view, ~s(a[href="/n/estudio/claims"]), "Ver todas las fichas")
  end

  test "UX1 Actividad is a placeholder until its phase", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/activity")
    assert has_element?(view, "h1", "Actividad")
    assert has_element?(view, ".cj-empty")
  end

  test "UX1 old addresses redirect to the new ones", %{conn: conn} do
    assert conn |> get("/n/estudio/settings/api-keys") |> redirected_to() ==
             "/n/estudio/connect"
  end

  test "F8a the retired Mapa addresses lead to Explorar", %{conn: conn} do
    for path <- ~w(/map /map/areas/ventas /map/claims/abc /map/path?desde=a&hasta=b) do
      assert conn |> get("/n/estudio" <> path) |> redirected_to() == "/n/estudio/explore"
    end
  end

  test "UX1 the account page shows the e-mail, the networks, the keys and how to leave", %{
    conn: conn,
    user: user
  } do
    {:ok, view, html} = live(conn, "/settings?net=estudio")

    assert html =~ user.email
    assert has_element?(view, ~s(#settings a[href="/networks?todas=1"]))
    assert has_element?(view, ~s(#settings a[href="/n/estudio/connect"]))
    assert has_element?(view, ~s(#settings a[href="/log-out"]), "Salir")
    refute has_element?(view, "#network-admin")
    refute has_element?(view, "#instance-admin")
  end

  test "UX1 a network admin also reaches the administration and the costs", %{conn: _conn} do
    {:ok, view, _} = live(admin_conn(), "/settings?net=estudio")

    assert has_element?(view, ~s(#network-admin a[href="/n/estudio/admin"]))
    assert has_element?(view, ~s(#network-admin a[href="/n/estudio/admin?tab=costs"]))
  end

  test "UX1 an instance admin finds the instance screens", %{conn: _conn} do
    {conn, _user} = log_in(build_conn(), ["admin"])

    {:ok, view, _} = live(conn, "/settings")

    assert has_element?(view, ~s(#instance-admin a[href="/admin/networks"]))
  end

  test "UX1 the account page of a network one does not belong to offers nothing of it", %{
    conn: conn
  } do
    McpHelpers.create_network("ajena")

    {:ok, view, _} = live(conn, "/settings?net=ajena")

    refute has_element?(view, ~s(#settings a[href="/n/ajena/connect"]))
  end

  test "UX1 nobody logged in reaches the account page" do
    assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), "/settings")
  end
end
