defmodule TejenteWeb.ExternalSystemsLiveTest do
  # Settings > External systems (XS1-XS13, ADR-141), for the administrators of a network.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.NetworkMailHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Networks.Memberships.Application.SetNetworkAdmin
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{McpHelpers, RecordingSender}

  @url "https://hooks.example.com/in?key=plain-in-url"

  setup %{conn: conn} do
    restore_mail()
    instance_mail()
    network_answers()
    RecordingSender.use_in_test()

    network = McpHelpers.create_network(McpHelpers.unique("red"))

    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member(network, admin, "ana", [], true)
    {second_conn, second} = log_in(build_conn())
    McpHelpers.add_member(network, second, "eva", [], true)
    {luis_conn, luis} = log_in(build_conn())
    McpHelpers.add_member(network, luis, "luis", [])

    %{
      conn: admin_conn,
      admin: admin,
      second: second_conn,
      second_user: second,
      luis: luis_conn,
      network: network
    }
  end

  defp systems(network, rest \\ ""), do: "/n/#{network}/settings/systems" <> rest

  # fills the form and returns the page of the new system with what it showed once
  defp register(conn, network, attrs \\ %{}) do
    {:ok, view, _} = live(conn, systems(network, "/new"))

    params = Map.merge(%{name: "n8n", address: @url, scope: "all"}, attrs)
    view |> form("#system-form", system: params) |> render_submit()
    view
  end

  defp pin do
    assert_receive {:instance_mail, %{"text" => text}}, 2000
    [_, pin] = Regex.run(~r/^(\d{6})$/m, text)
    pin
  end

  defp confirm(view, pin) do
    view |> form("#pin-form", pin: pin) |> render_submit()
    render_async(view, 5000)
  end

  defp secret_of(view),
    do:
      view
      |> element("#secret-value")
      |> render()
      |> then(&Regex.run(~r/whsec_[^<\s]+/, &1))
      |> hd()

  defp system_id(view) do
    [_, id] = Regex.run(~r/data-system="([^"]+)"/, render(view))
    id
  end

  defp wrong(pin), do: if(pin == "000000", do: "000001", else: "000000")

  test "XS13 the grid of Settings has a tile that leads to the systems", %{
    conn: conn,
    network: network
  } do
    {:ok, grid, _} = live(conn, "/n/#{network}/settings")

    assert has_element?(
             grid,
             ~s(a#tile-systems[href="#{systems(network)}"]),
             "Sistemas externos"
           )

    {:ok, list, _} = live(conn, systems(network))
    assert has_element?(list, "#no-systems")
    assert has_element?(list, ~s(a#new-system[href="#{systems(network, "/new")}"]))
  end

  test "XS2 a member who is not an administrator cannot enter any of its pages", %{
    luis: luis,
    conn: conn,
    network: network
  } do
    view = register(conn, network)
    id = system_id(view)

    for rest <- ["", "/new", "/" <> id] do
      assert {:error, {:redirect, %{to: to}}} = live(luis, systems(network, rest))
      assert to == "/n/#{network}"
    end
  end

  test "XS3 registering shows the secret once and mails the PIN, naming network, system and host",
       %{
         conn: conn,
         admin: admin,
         network: network
       } do
    view = register(conn, network)
    secret = secret_of(view)

    assert_receive {:instance_mail, mail}, 2000
    assert mail["to"] == [admin.email]
    assert mail["text"] =~ network
    assert mail["text"] =~ "n8n"
    assert mail["text"] =~ "hooks.example.com"
    refute mail["text"] =~ "plain-in-url"
    refute mail["text"] =~ secret

    assert has_element?(view, "#system-state", "Pendiente")
    assert has_element?(view, "#pin-form")
    refute_received {:external_message, _}

    {:ok, again, html} = live(conn, systems(network, "/" <> system_id(view)))
    refute has_element?(again, "#secret-value")
    refute html =~ secret

    {:ok, _list, listed} = live(conn, systems(network))
    refute listed =~ secret
    refute listed =~ "plain-in-url"
  end

  test "XS5 the right PIN and a 200 make it active", %{conn: conn, network: network} do
    view = register(conn, network)
    html = confirm(view, pin())

    assert has_element?(view, "#system-state", "Activo")
    refute has_element?(view, "#pin-form")
    assert_received {:external_message, message}
    assert message.url == @url
    assert html =~ "200"

    {:ok, list, _} = live(conn, systems(network))
    assert has_element?(list, "#systems", "Activo")
    assert has_element?(list, "#systems", "hooks.example.com")
  end

  test "XS4 a wrong PIN leaves it pending and says so, and nothing leaves", %{
    conn: conn,
    network: network
  } do
    view = register(conn, network)
    confirm(view, wrong(pin()))

    assert has_element?(view, "#system-error", "PIN")
    assert has_element?(view, "#system-state", "Pendiente")
    refute_received {:external_message, _}
  end

  test "XS4 after the fifth wrong PIN the right one no longer works", %{
    conn: conn,
    network: network
  } do
    view = register(conn, network)
    pin = pin()

    for _ <- 1..5, do: confirm(view, wrong(pin))
    confirm(view, pin)

    assert has_element?(view, "#system-state", "Pendiente")
    assert has_element?(view, "#system-error", "PIN")
    refute_received {:external_message, _}
  end

  test "XS4 an expired PIN leaves it pending, and another one can be asked for", %{
    conn: conn,
    network: network
  } do
    view = register(conn, network)
    pin = pin()

    Repo.query!(
      "UPDATE knowledge.external_system_pins SET expires_at = now() - interval '1 second' WHERE network_id = $1",
      [network]
    )

    confirm(view, pin)
    assert has_element?(view, "#system-state", "Pendiente")
    refute_received {:external_message, _}

    view |> element("#resend-pin") |> render_click()
    confirm(view, pin())
    assert has_element?(view, "#system-state", "Activo")
  end

  for {name, answer, text} <- [
        {"204", {:ok, 204}, "204"},
        {"302", {:ok, 302}, "302"},
        {"500", {:ok, 500}, "500"},
        {"no answer", {:error, :unreachable}, "conectar"},
        {"a timeout", {:error, :timeout}, "a tiempo"},
        {"a certificate", {:error, :certificate}, "certificado"},
        {"a refused address", {:error, :refused_address}, "internet pública"}
      ] do
    test "XS5 #{name} leaves it pending with its reason, and the test can be repeated", %{
      conn: conn,
      network: network
    } do
      RecordingSender.answer(unquote(Macro.escape(answer)))
      view = register(conn, network)
      confirm(view, pin())

      assert has_element?(view, "#system-state", "Pendiente")
      assert has_element?(view, "#last-test", unquote(text))

      {:ok, again, _} = live(conn, systems(network, "/" <> system_id(view)))
      assert has_element?(again, "#last-test", unquote(text))
      refute has_element?(again, "#pin-form")

      RecordingSender.answer({:ok, 200})
      again |> element("#run-test") |> render_click()
      render_async(again, 5000)
      assert has_element?(again, "#system-state", "Activo")
    end
  end

  test "XS7 another address asks for the PIN and the test, and says the previous one goes on", %{
    conn: conn,
    network: network
  } do
    view = register(conn, network)
    confirm(view, pin())

    view
    |> form("#system-form", system: %{address: "https://other.example.com/in"})
    |> render_submit()

    assert has_element?(view, "#system-state", "Pendiente")
    assert has_element?(view, "#in-use", "hooks.example.com")
    confirm(view, pin())
    assert has_element?(view, "#system-state", "Activo")
  end

  test "XS7 a new secret is shown once; disabling and enabling", %{conn: conn, network: network} do
    view = register(conn, network)
    first = secret_of(view)
    confirm(view, pin())

    view |> element("#new-secret") |> render_click()
    assert secret_of(view) != first
    assert has_element?(view, "#system-state", "Pendiente")
    confirm(view, pin())

    view |> element("#disable") |> render_click()
    assert has_element?(view, "#system-state", "Desactivado")
    refute has_element?(view, "#secret-value")

    view |> element("#enable") |> render_click()
    render_async(view, 5000)
    assert has_element?(view, "#system-state", "Activo")
    assert has_element?(view, "#history", "Desactivado")
  end

  test "XS2 who stopped being administrator with the page open can do nothing", %{
    conn: conn,
    second: still,
    second_user: second,
    network: network
  } do
    view = register(conn, network)
    id = system_id(view)
    pin = pin()
    {:ok, list, _} = live(conn, systems(network, "/new"))

    {:ok, _} =
      SetNetworkAdmin.run(%{
        actor: Actor.user(second.id, []),
        network: network,
        actor_id: "ana",
        admin: false
      })

    view |> form("#pin-form", pin: pin) |> render_submit()
    assert_redirect(view, "/n/#{network}", 5000)
    refute_received {:external_message, _}

    assert {:error, {:redirect, _}} =
             list
             |> form("#system-form", system: %{name: "x", address: @url, scope: "all"})
             |> render_submit()

    {:ok, check, _} = live(still, systems(network, "/" <> id))
    assert has_element?(check, "#system-state", "Pendiente")
  end

  test "XS3 without mail the page says so, links to E-mail and registers nothing", %{
    conn: conn,
    network: network
  } do
    no_instance_mail()
    {:ok, view, _} = live(conn, systems(network))

    assert has_element?(view, ~s(#no-mail a[href="/n/#{network}/settings/email"]))

    {:ok, form, _} = live(conn, systems(network, "/new"))
    assert has_element?(form, "#no-mail")
    refute has_element?(form, "#system-form")
    render_hook(form, "register", %{"system" => %{"name" => "x", "address" => @url}})

    {:ok, list, _} = live(conn, systems(network))
    assert has_element?(list, "#no-systems")
  end

  test "XS11 neither the secret, the PIN nor the address reaches the log", %{
    conn: conn,
    network: network
  } do
    previous = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: previous) end)

    {{secret, pin}, log} =
      with_log([level: :debug], fn ->
        view = register(conn, network)
        secret = secret_of(view)
        pin = pin()
        confirm(view, pin)
        {secret, pin}
      end)

    refute log =~ secret
    refute log =~ "plain-in-url"
    refute log =~ ~s("pin" => "#{pin}")
  end

  test "XS6 the PINs count against the address the person comes from, behind a proxy too", %{
    conn: conn,
    network: network
  } do
    register(Plug.Conn.put_req_header(conn, "x-forwarded-for", "203.0.113.7"), network)

    register(Plug.Conn.put_req_header(conn, "x-forwarded-for", "203.0.113.8"), network, %{
      name: "other"
    })

    %{rows: rows} =
      Repo.query!(
        "SELECT DISTINCT ip_hash FROM knowledge.external_system_pins WHERE network_id = $1",
        [network]
      )

    assert length(rows) == 2
  end

  test "XS13 the pages are in English too", %{conn: conn, network: network} do
    conn = Plug.Conn.put_req_header(conn, "accept-language", "en")
    {:ok, view, html} = live(conn, systems(network))

    assert html =~ "External systems"
    assert has_element?(view, "#new-system", "Register a system")
  end
end
