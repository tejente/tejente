defmodule TejenteWeb.NetworkMailLiveTest do
  # ML6: Settings > E-mail of a network, for its administrators.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.NetworkMailHelpers

  alias TejenteWeb.Mail
  alias TejenteWeb.Test.{FakeSmtp, McpHelpers}

  @secret "re_very_secret_key_42"

  setup %{conn: conn} do
    restore_mail()
    instance_mail()
    network_answers()

    # the limit of tests is counted by network, and lives as long as the server
    network = McpHelpers.create_network(McpHelpers.unique("red"))

    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member(network, admin, "ana", [], true)
    {luis_conn, luis} = log_in(build_conn())
    McpHelpers.add_member(network, luis, "luis", [])

    %{conn: admin_conn, luis: luis_conn, admin: admin, network: network}
  end

  defp open(conn, network), do: live(conn, "/n/#{network}/settings/email")

  defp resend(view, attrs \\ %{}) do
    view |> form("#mail-form", mail: %{provider: "resend"}) |> render_change()

    view
    |> form("#mail-form",
      mail: Map.merge(%{from: "red@own.es", secret_value: @secret}, attrs)
    )
    |> render_submit()

    render_async(view, 5000)
  end

  test "ML6 the grid of the network leads to Settings, a second grid with General and E-mail", %{
    conn: conn,
    network: network
  } do
    {:ok, menu, _} = live(conn, "/n/#{network}")

    assert has_element?(
             menu,
             ~s(a#tile-settings[href="/n/#{network}/settings"]),
             "Configuraciones"
           )

    {:ok, grid, _} = live(conn, "/n/#{network}/settings")

    assert has_element?(
             grid,
             ~s(a#tile-general[href="/n/#{network}/settings/network"]),
             "General"
           )

    assert has_element?(grid, ~s(a#tile-email[href="/n/#{network}/settings/email"]), "Correo")
  end

  test "ML6 a member, the administrator of another network and the instance account cannot enter",
       %{
         luis: luis,
         network: network
       } do
    other = McpHelpers.create_network(McpHelpers.unique("otra"))
    {other_conn, other_admin} = log_in(build_conn())
    McpHelpers.add_member(other, other_admin, "eva", [], true)
    {instance_conn, _} = log_in(build_conn(), ["instance_admin"])

    for path <- ["/n/#{network}/settings", "/n/#{network}/settings/email"] do
      assert {:error, {:redirect, %{to: to}}} = live(luis, path)
      assert to == "/n/#{network}"

      for conn <- [other_conn, instance_conn] do
        assert {:error, {:redirect, %{to: "/networks"}}} = live(conn, path)
      end
    end
  end

  test "ML6 test and save: it sends to the administrator, saves and never shows the secret", %{
    conn: conn,
    admin: admin,
    network: network
  } do
    {:ok, view, _} = open(conn, network)
    assert has_element?(view, "#mail-state", "usa el correo de la instancia")

    log = capture_log([level: :debug], fn -> resend(view) end)
    refute log =~ @secret

    assert_received {:network_mail, %{"to" => [to], "key" => @secret, "from" => "red@own.es"}}
    assert to == admin.email
    refute_received {:instance_mail, _}

    assert has_element?(view, "#mail-info", "guardado")
    assert has_element?(view, "#mail-state", "usa su propio correo")
    refute render(view) =~ @secret

    {:ok, view, html} = open(conn, network)
    refute html =~ @secret
    assert has_element?(view, ~s(input#mail_from[value="red@own.es"]))
    assert html =~ "Guardada. Déjalo vacío para conservarla."

    # left empty, the stored one is kept and used for the test
    resend(view, %{from: "otra@own.es", secret_value: ""})
    assert_received {:network_mail, %{"key" => @secret, "from" => "otra@own.es"}}
    assert has_element?(view, "#mail-info", "guardado")
  end

  test "ML6 a failed test saves nothing and keeps what there was, with no text of the server", %{
    conn: conn,
    admin: admin,
    network: network
  } do
    network_answers(401)
    {:ok, view, _} = open(conn, network)
    capture_log(fn -> resend(view) end)
    assert has_element?(view, "#mail-error", "No se ha guardado nada")
    assert has_element?(view, "#mail-error", "clave")
    assert view(network, admin) == nil

    own_mail(network, admin, "antes@own.es")
    capture_log(fn -> resend(view, %{from: "despues@own.es"}) end)
    assert %{from: "antes@own.es"} = view(network, admin)
  end

  test "ML6 a new server, port or user without the secret is refused", %{
    conn: conn,
    network: network
  } do
    certs = FakeSmtp.certificates()
    server = FakeSmtp.start(mode: :starttls, certs: certs)
    Application.put_env(:tejente_web, Mail.NetworkMail, allow_private: true, ssl: certs.client)

    fields = %{
      from: "red@own.es",
      host: "localhost",
      port: Integer.to_string(server.port),
      encryption: "starttls",
      username: "red",
      secret_value: "smtp-pass"
    }

    {:ok, view, _} = open(conn, network)
    view |> form("#mail-form", mail: fields) |> render_submit()
    render_async(view, 5000)
    assert has_element?(view, "#mail-info")

    for change <- [%{host: "127.0.0.1"}, %{port: "587"}, %{username: "otro"}] do
      view
      |> form("#mail-form", mail: Map.merge(%{fields | secret_value: ""}, change))
      |> render_submit()

      render_async(view, 5000)
      assert has_element?(view, "#mail-error", "Escribe la contraseña")

      view |> form("#mail-form", mail: %{fields | secret_value: ""}) |> render_change()
    end
  end

  test "ML6 an internal server or an unusual port is refused and said", %{
    conn: conn,
    network: network
  } do
    certs = FakeSmtp.certificates()
    server = FakeSmtp.start(mode: :starttls, certs: certs)
    Application.put_env(:tejente_web, Mail.NetworkMail, ssl: certs.client)
    {:ok, view, _} = open(conn, network)

    for {port, text} <- [
          {Integer.to_string(server.port), "puertos 465, 587 y 2525"},
          {"587", "no está en la internet pública"}
        ] do
      view
      |> form("#mail-form",
        mail: %{from: "red@own.es", host: "localhost", port: port, secret_value: ""}
      )
      |> render_submit()

      render_async(view, 5000)
      assert has_element?(view, "#mail-error", text)
    end

    assert FakeSmtp.lines(server) == []
  end

  test "ML6 a sender that is not an address is refused before anything is sent", %{
    conn: conn,
    network: network
  } do
    {:ok, view, _} = open(conn, network)
    view |> form("#mail-form", mail: %{from: "nadie", host: "a.es"}) |> render_submit()
    assert has_element?(view, "#mail-error", "remitente")
    refute_received {:network_mail, _}
  end

  test "ML6 at most 10 tests per network and hour", %{conn: conn, network: network} do
    network_answers(500)
    {:ok, view, _} = open(conn, network)

    capture_log(fn ->
      for _ <- 1..10, do: resend(view)
    end)

    for _ <- 1..10, do: assert_received({:network_mail, _})
    resend(view)
    assert has_element?(view, "#mail-error", "Demasiadas pruebas")
    refute_received {:network_mail, _}
  end

  test "ML7 the administrator sees why its own mail failed until one goes out well", %{
    conn: conn,
    admin: admin,
    network: network
  } do
    own_mail(network, admin)
    network_answers(401)
    message = %{to: "a@b.es", subject: "x", text: "x", html: "<p>x</p>"}
    capture_log(fn -> Mail.deliver_for(network, message) end)

    {:ok, view, _} = open(conn, network)
    assert has_element?(view, "#mail-failure", "Su propio correo falló")
    assert has_element?(view, "#mail-failure", "correo de la instancia")

    network_answers()
    Mail.deliver_for(network, message)
    {:ok, view, _} = open(conn, network)
    refute has_element?(view, "#mail-failure")
  end

  test "ML6 stop using it goes back to the one of the instance, or to none", %{
    conn: conn,
    admin: admin,
    network: network
  } do
    own_mail(network, admin)
    {:ok, view, _} = open(conn, network)
    view |> element("#stop-using") |> render_click()
    assert view(network, admin) == nil
    assert has_element?(view, "#mail-state", "usa el correo de la instancia")

    no_instance_mail()
    {:ok, view, _} = open(conn, network)
    assert has_element?(view, "#mail-state", "no tiene correo")
  end

  test "ML6 an administrator demoted with the page open is sent away at the next refresh", %{
    conn: conn,
    network: network
  } do
    {_, eva} = log_in(build_conn())
    McpHelpers.add_member(network, eva, "eva", [], true)
    {:ok, view, _} = open(conn, network)

    {:ok, _} =
      Tejente.Networks.Memberships.Application.SetNetworkAdmin.run(%{
        actor: Tejente.Shared.Actor.user(eva.id, []),
        network: network,
        actor_id: "ana",
        admin: false
      })

    send(view.pid, {:network_changed, network})
    flash = assert_redirect(view, "/n/#{network}")
    assert flash["error"] =~ "administr"
  end

  test "ML5 the export of the network by the instance account has nothing of its mail", %{
    admin: admin,
    network: network
  } do
    own_mail(network, admin, "red@own.es", @secret)
    {instance, _} = log_in(build_conn(), ["instance_admin"])
    body = instance |> get("/admin/networks/#{network}/export") |> response(200)
    refute body =~ @secret
    refute body =~ "red@own.es"
  end
end
