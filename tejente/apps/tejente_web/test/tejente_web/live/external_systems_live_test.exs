defmodule TejenteWeb.ExternalSystemsLiveTest do
  # Settings > External systems (XS1-XS13, ADR-141), for the administrators of a network.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.NetworkMailHelpers

  alias Tejente.Knowledge.ExternalSystems.Domain.Delivery
  alias Tejente.Knowledge.Infrastructure.Stores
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

  # a notice of a case, as the queue leaves it, with what became of its last try
  defp delivery!(network, system, fields) do
    now = DateTime.utc_now()
    scope = TejenteWeb.Composition.scheduled_deps(network).scope
    store = Stores.postgres().deliveries

    delivery =
      Delivery.new(%{
        id: "msg_" <> McpHelpers.unique("d"),
        system_id: system,
        case_id: "case_1",
        area: "regulations",
        event_id: McpHelpers.unique("ev"),
        event: "case.advanced",
        stream: "case:case_1",
        number: 1,
        at: now
      })

    Stores.postgres().uow.in_areas(scope, [], fn tx ->
      :ok = store.enqueue(tx, delivery)
      store.save(tx, struct!(delivery, fields))
    end)

    delivery
  end

  defp active(conn, network) do
    view = register(conn, network)
    confirm(view, pin())
    assert_received {:external_message, _}
    {view, system_id(view)}
  end

  test "XN12 the page shows the last deliveries and sends one again with its id", %{
    conn: conn,
    network: network
  } do
    {_view, id} = active(conn, network)

    failed =
      delivery!(network, id,
        state: :dropped,
        result: :expired,
        status: 500,
        attempts: 16,
        tried_at: DateTime.utc_now()
      )

    {:ok, view, _} = live(conn, systems(network, "/" <> id))
    assert has_element?(view, "#deliveries", "case.advanced")
    assert has_element?(view, "#deliveries", "16")
    assert has_element?(view, "#deliveries", "48 horas")
    assert has_element?(view, ~s(#deliveries a[href="/n/#{network}/cases/case_1"]))
    assert has_element?(view, "#failing")

    view |> element(~s(button[phx-value-delivery="#{failed.id}"])) |> render_click()
    assert has_element?(view, "#system-info")
    assert has_element?(view, "#deliveries", "En espera")
    refute has_element?(view, "#failing")
  end

  test "XN12 the page says why one that is being sent is not sent again", %{
    conn: conn,
    network: network
  } do
    {_view, id} = active(conn, network)

    out =
      delivery!(network, id, attempts: 1, lease_until: DateTime.add(DateTime.utc_now(), 60))

    {:ok, view, _} = live(conn, systems(network, "/" <> id))
    view |> element(~s(button[phx-value-delivery="#{out.id}"])) |> render_click()
    assert has_element?(view, "[role=alert]", "Ese aviso se está enviando ahora mismo")
  end

  test "XN12 a failing system is marked in the list and on the tile of Settings", %{
    conn: conn,
    network: network
  } do
    {_view, id} = active(conn, network)
    {:ok, list, _} = live(conn, systems(network))
    refute has_element?(list, "#system-#{id}", "Está fallando")

    delivery!(network, id,
      result: :unreachable,
      attempts: 1,
      tried_at: DateTime.utc_now()
    )

    {:ok, list, _} = live(conn, systems(network))
    assert has_element?(list, "#system-#{id}", "Está fallando")
    {:ok, grid, _} = live(conn, "/n/#{network}/settings")
    assert has_element?(grid, "a#tile-systems", "Un sistema está fallando")
  end

  test "XN12 send a test calls an active system and says what it answered", %{
    conn: conn,
    network: network
  } do
    {view, _id} = active(conn, network)
    RecordingSender.answer({:ok, 503})

    view |> element("#send-test") |> render_click()
    render_async(view, 5000)

    assert_received {:external_message, message}
    assert message.body =~ ~s("type":"test")
    assert has_element?(view, "#system-error", "503")
    assert has_element?(view, "#system-state", "Activo")
  end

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

    assert has_element?(view, "#system-state", "Pendiente")
    assert has_element?(view, "#system-error", "PIN")
    refute has_element?(view, "#pin-form")
    assert has_element?(view, "#no-pin")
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

    {:ok, again, html} = live(conn, systems(network, "/" <> system_id(view)))
    refute has_element?(again, "#pin-form")
    assert has_element?(again, "#no-pin")
    refute html =~ "El PIN que enviamos"

    confirm(view, pin)
    assert has_element?(view, "#system-state", "Pendiente")
    refute has_element?(view, "#pin-form")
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

  test "XS7 enabling one never confirmed says that no test is sent, and speaks of no sent PIN", %{
    conn: conn,
    network: network
  } do
    view = register(conn, network)
    view |> element("#disable") |> render_click()

    assert has_element?(view, "#enable", "Activar")
    refute has_element?(view, "#enable", "prueba")
    assert has_element?(view, "#enable-note", "PIN")

    html = view |> element("#enable") |> render_click()
    html = html <> render_async(view, 5000)

    assert has_element?(view, "#system-info", "no se ha enviado ninguna prueba")
    assert has_element?(view, "#no-pin")
    refute has_element?(view, "#pin-form")
    refute html =~ "El PIN que enviamos"
    refute_received {:external_message, _}
  end

  test "XS7 enabling one changed while disabled says that no test is sent", %{
    conn: conn,
    network: network
  } do
    view = register(conn, network)
    confirm(view, pin())
    view |> element("#disable") |> render_click()

    assert has_element?(view, "#enable", "Activar y enviar la prueba")
    refute has_element?(view, "#enable-note")

    view
    |> form("#system-form", system: %{address: "https://other.example.com/in"})
    |> render_submit()

    refute has_element?(view, "#enable", "prueba")
    assert has_element?(view, "#enable-note")
  end

  test "XS6 a test whose system changed meanwhile says that its answer does not count", %{
    conn: conn,
    network: network
  } do
    view = register(conn, network)

    RecordingSender.answer(fn ->
      Repo.query!(
        "UPDATE knowledge.external_systems SET disabled = true WHERE network_id = $1",
        [network]
      )

      {:ok, 200}
    end)

    confirm(view, pin())

    assert has_element?(view, "#system-error", "cambió")
    assert has_element?(view, "#system-state", "Desactivado")
  end

  test "XS11 one that cannot be read asks for the address to be written again", %{
    conn: conn,
    network: network
  } do
    view = register(conn, network)
    confirm(view, pin())
    path = systems(network, "/" <> system_id(view))

    key = Application.fetch_env!(:tejente_knowledge, :event_secret_key)
    on_exit(fn -> Application.put_env(:tejente_knowledge, :event_secret_key, key) end)
    other = Base.encode64(:crypto.strong_rand_bytes(32))
    Application.put_env(:tejente_knowledge, :event_secret_key, other)

    {:ok, again, _} = live(conn, path)
    again |> element("#new-secret") |> render_click()

    assert has_element?(again, "#system-error", "escribe de nuevo la dirección")
  end

  for {event, form_params} <- [
        {"register", quote(do: %{name: "n8n", address: @url, scope: "all"})},
        {"save", quote(do: %{name: "renamed"})}
      ] do
    test "XS11 a crash on #{event} leaves no address in the log", %{conn: conn, network: network} do
      path =
        if unquote(event) == "register" do
          systems(network, "/new")
        else
          view = register(conn, network)
          confirm(view, pin())
          systems(network, "/" <> system_id(view))
        end

      # before the page mounts: it takes its adapters then
      crash_on_write()
      {:ok, view, _} = live(conn, path)
      Process.flag(:trap_exit, true)

      log =
        capture_log(fn ->
          try do
            view |> form("#system-form", system: unquote(form_params)) |> render_submit()
          catch
            :exit, _ -> :crashed
          end

          Process.sleep(200)
        end)

      refute log =~ "plain-in-url"
      assert has_element?(view, "#system-error")
    end
  end

  defp crash_on_write do
    adapters = Application.get_env(:tejente_web, TejenteWeb.Composition)

    Application.put_env(
      :tejente_web,
      TejenteWeb.Composition,
      Keyword.put(adapters, :external_systems, TejenteWeb.Test.CrashingSystemStore)
    )
  end

  test "XS4 the PINs count against the address the person comes from, behind a proxy too", %{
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

  test "NI22 one that came with an import says so, here and in the settings, until it is confirmed",
       %{conn: conn, network: network} do
    id = conn |> register(network) |> system_id()
    _registered = pin()

    Repo.query!(
      "UPDATE knowledge.external_systems SET waits_confirmation = true WHERE id = $1",
      [id]
    )

    {:ok, list, _} = live(conn, systems(network))
    assert has_element?(list, "#systems-waiting", "n8n")
    # the settings say it only of one a workflow uses
    {:ok, settings, _} = live(conn, "/n/#{network}/settings")
    refute has_element?(settings, "#tile-systems.cj-tile-warn")

    {:ok, view, _} = live(conn, systems(network, "/" <> id))
    assert has_element?(view, "#waiting-confirmation", "aquí no se ha confirmado")
    refute has_element?(view, "#secret-value")

    # without mail there would be no PIN to confirm it with
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)
    Application.delete_env(:tejente_web, TejenteWeb.Mail)
    {:ok, no_mail, _} = live(conn, systems(network, "/" <> id))
    assert has_element?(no_mail, "#make-secret[disabled]")
    Application.put_env(:tejente_web, TejenteWeb.Mail, mail)

    view |> element("#make-secret") |> render_click()
    assert "whsec_" <> _ = secret_of(view)
    refute has_element?(view, "#make-secret")
    confirm(view, pin())
    refute has_element?(view, "#waiting-confirmation")

    {:ok, list, _} = live(conn, systems(network))
    refute has_element?(list, "#systems-waiting")
  end
end
