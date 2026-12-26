defmodule TejenteWeb.SecretsTest do
  # One-time secrets over the web (OS13-OS20, ADR-103): the sender's screen, the public pickup and what
  # must never reach the database or a log. The browser's encryption is played here with `:crypto`, in the
  # format `assets/js/secret_crypto.js` writes (its own checks are in `secrets_crypto_test.exs`).
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @network "estudio"
  @plaintext "correct-horse BatteryStaple 93!x"
  @subject "Wifi of the site office"
  @aad "tejente-secret|v1|estudio"

  defmodule CaptureMail do
    @moduledoc false
    @behaviour TejenteWeb.Mail

    @impl true
    def deliver(message, config) do
      send(config[:notify], {:mail, message})
      :ok
    end
  end

  setup %{conn: conn} do
    %{conn: conn, user: ana} = WebHelpers.network_with_members(conn, @network)
    %{conn: conn, ana: ana}
  end

  defp mail_on do
    previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: CaptureMail,
      public_url: "http://localhost",
      notify: self()
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)
  end

  # ── the browser ──────────────────────────────────────────────────────────────────────────────

  defp encrypt(text) do
    key = :crypto.strong_rand_bytes(32)
    iv = :crypto.strong_rand_bytes(12)

    {data, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, text, @aad, 16, true)

    %{key: key, iv: iv, ciphertext: data <> tag}
  end

  defp decrypt(%{"ciphertext" => ciphertext, "iv" => iv}, key) do
    sealed = Base.url_decode64!(ciphertext, padding: false)
    {data, tag} = :erlang.split_binary(sealed, byte_size(sealed) - 16)
    iv = Base.url_decode64!(iv, padding: false)
    :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, data, @aad, tag, false)
  end

  defp params(sealed, extra) do
    Map.merge(
      %{
        "subject" => @subject,
        "ciphertext" => Base.url_encode64(sealed.ciphertext, padding: false),
        "iv" => Base.url_encode64(sealed.iv, padding: false),
        "ttl" => "86400",
        "email" => ""
      },
      extra
    )
  end

  defp send_secret(conn, extra \\ %{}, plaintext \\ @plaintext) do
    {:ok, view, _html} = live(conn, "/n/#{@network}/secrets")
    sealed = encrypt(plaintext)
    render_hook(view, "create", params(sealed, extra))
    assert_reply view, %{ok: true, token: token}
    %{token: token, key: sealed.key, view: view}
  end

  defp pickup(path, body, ip \\ nil) do
    conn = if ip, do: put_req_header(build_conn(), "x-forwarded-for", ip), else: build_conn()
    post(conn, "/s/" <> path, Map.put_new(body, "network", @network))
  end

  defp open(token), do: pickup("open", %{"token" => token})
  defp reveal(token, extra \\ %{}), do: pickup("reveal", Map.put(extra, "token", token))

  defp send_pin(token) do
    assert json_response(pickup("pin", %{"token" => token}), 200)
    assert_receive {:mail, message}, 2000
    [_, pin] = Regex.run(~r/\b(\d{6})\b/, message.text)
    {pin, message}
  end

  defp wrong(pin), do: if(pin == "000000", do: "000001", else: "000000")

  defp text_of(html), do: html |> LazyHTML.from_fragment() |> LazyHTML.text()

  # every row of every table of the schema, as text
  defp dump do
    %{rows: tables} =
      Repo.query!(
        "SELECT table_schema, table_name FROM information_schema.tables WHERE table_type = 'BASE TABLE' AND table_schema NOT IN ('pg_catalog', 'information_schema')"
      )

    Enum.map_join(tables, "\n", fn [schema, table] ->
      %{rows: rows} = Repo.query!(~s|SELECT t::text FROM "#{schema}"."#{table}" t|)
      Enum.map_join(rows, "\n", &hd/1)
    end)
  end

  defp forms_of(secret) do
    [
      secret,
      Base.encode64(secret),
      Base.encode64(secret, padding: false),
      Base.url_encode64(secret, padding: false),
      Base.encode16(secret),
      Base.encode16(secret, case: :lower),
      inspect(secret, limit: :infinity, printable_limit: :infinity)
    ]
  end

  # ── the sender's screen ──────────────────────────────────────────────────────────────────────

  test "OS13 the secret is typed in fields no form can send", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/n/#{@network}/secrets")
    page = LazyHTML.from_fragment(html)

    text = LazyHTML.query(page, "#secret-text")
    assert Enum.count(text) == 1
    assert LazyHTML.attribute(text, "name") == []
    assert Enum.count(LazyHTML.query(page, "#secret-send")) == 1
    assert Enum.empty?(LazyHTML.query(page, "#secret-send form"))
    assert Enum.empty?(LazyHTML.query(page, "form #secret-text"))

    for name <- ~w(secret-subject secret-ttl) do
      assert LazyHTML.attribute(LazyHTML.query(page, "#" <> name), "name") == []
    end

    button = LazyHTML.query(page, "#secret-create")
    assert LazyHTML.attribute(button, "type") == ["button"]
    # without the script nothing can be pressed
    assert LazyHTML.attribute(button, "disabled") == [""]
  end

  test "OS13 without mail the link travels alone and both screens say so", %{
    conn: conn,
    ana: ana
  } do
    {:ok, _view, html} = live(conn, "/n/#{@network}/secrets")
    assert html =~ "Esta instalación no envía correo"
    refute html =~ "secret-email"

    %{token: token, key: key} = send_secret(conn)

    page = get(build_conn(), "/s")
    assert html_response(page, 200) =~ "id=\"pickup\""

    for _ <- 1..2 do
      shown = text_of(html_response(open(token), 200))
      assert shown =~ "ana"
      assert shown =~ ana.email
      assert shown =~ @network
      assert shown =~ @subject
      assert shown =~ "Asunto escrito por quien lo envía"
      assert shown =~ "cualquiera que tenga el enlace"
    end

    content = json_response(reveal(token), 200)
    assert decrypt(content, key) == @plaintext
    assert json_response(reveal(token), 404)
  end

  test "OS14 used, expired, cancelled and unknown links answer the same", %{conn: conn} do
    mail_on()
    extra = %{"email" => "guest@example.com"}
    %{token: used} = send_secret(conn, extra)
    {pin, _mail} = send_pin(used)
    assert json_response(reveal(used, %{"pin" => pin}), 200)

    %{token: cancelled, view: view} = send_secret(conn, extra)
    %{rows: [[id]]} = Repo.query!("SELECT id FROM knowledge.secrets WHERE state = 'pending'")
    render_click(view, "cancel", %{"id" => id})

    %{token: expired} = send_secret(conn, Map.put(extra, "ttl", "60"))

    Repo.query!(
      "UPDATE knowledge.secrets SET expires_at = now() - interval '1 second' WHERE state = 'pending'"
    )

    for path <- ~w(open pin reveal) do
      answers =
        for token <- [used, cancelled, expired, "unknown", ""] do
          conn = pickup(path, %{"token" => token})
          {conn.status, conn.resp_body}
        end

      assert [{404, _}] = Enum.uniq(answers), path
    end

    other =
      pickup("open", %{"token" => used, "network" => "no-such-network"})

    assert {other.status, other.resp_body} == {404, open(used).resp_body}
  end

  test "OS6 two simultaneous reveals over the web give the content to exactly one", %{conn: conn} do
    %{token: token} = send_secret(conn)

    results =
      1..6
      |> Enum.map(fn _ -> Task.async(fn -> reveal(token).status end) end)
      |> Task.await_many()

    assert Enum.sort(results) == [200, 404, 404, 404, 404, 404]
  end

  test "OS15 the pickup is closed to caches, referrers, indexers, other scripts and forged posts",
       %{conn: conn} do
    %{token: token} = send_secret(conn)

    for conn <- [get(build_conn(), "/s"), open(token), reveal("nope")] do
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
      assert get_resp_header(conn, "x-robots-tag") == ["noindex, nofollow"]
      assert [csp] = get_resp_header(conn, "content-security-policy")
      assert csp =~ "default-src 'none'"
      assert csp =~ "script-src 'self';"
      assert csp =~ "frame-ancestors 'none'"
      refute csp =~ "unsafe"
    end

    html = html_response(get(build_conn(), "/s"), 200)
    assert html =~ "/assets/js/pickup.js"
    # no LiveView on this page: its join would send the address, fragment included
    refute html =~ "app.js"
    refute html =~ "data-phx"
    assert html =~ ~s(name="robots" content="noindex)

    assert_error_sent 403, fn ->
      build_conn()
      |> Plug.Test.init_test_session(%{})
      |> Map.update!(:private, &Map.delete(&1, :plug_skip_csrf_protection))
      |> post("/s/reveal", %{"network" => @network, "token" => token})
    end

    assert json_response(reveal(token), 200)
  end

  test "OS16 neither the database nor the logs of a whole exchange hold the text, the key or the token",
       %{conn: conn} do
    mail_on()
    level = Logger.level()
    on_exit(fn -> Logger.configure(level: level) end)

    {exchange, log} =
      with_log(fn ->
        Logger.configure(level: :debug)
        sent = send_secret(conn, %{"email" => "guest@example.com"})
        get(build_conn(), "/s")
        assert html_response(open(sent.token), 200)
        {pin, _mail} = send_pin(sent.token)
        assert json_response(reveal(sent.token, %{"pin" => wrong(pin)}), 403)
        content = json_response(reveal(sent.token, %{"pin" => pin}), 200)
        assert decrypt(content, sent.key) == @plaintext
        assert json_response(reveal(sent.token, %{"pin" => pin}), 404)
        Logger.configure(level: level)
        Map.put(sent, :pin, pin)
      end)

    # the logging was on: statements with their parameters, the requests and the event of the screen
    assert log =~ "knowledge.secrets"
    assert log =~ "create"
    assert log =~ "/s/reveal"
    assert log =~ "[FILTERED]"
    database = dump()
    assert database =~ @subject

    for secret <- [@plaintext, exchange.key, exchange.token],
        form <- forms_of(secret) do
      refute log =~ form
      refute database =~ form
    end

    refute log =~ exchange.pin
    refute database =~ ~r/[(,]#{exchange.pin}[,)]/
  end

  test "OS17 with mail the content needs the PIN of the address, which dies after 5 failures", %{
    conn: conn,
    ana: ana
  } do
    mail_on()
    {:ok, _view, html} = live(conn, "/n/#{@network}/secrets")
    assert html =~ "secret-email"
    refute html =~ "Esta instalación no envía correo"

    %{token: token, key: key} = send_secret(conn, %{"email" => "guest@example.com"})

    shown = text_of(html_response(open(token), 200))
    assert shown =~ "PIN"
    refute shown =~ "cualquiera que tenga el enlace"

    refused = json_response(reveal(token), 403)
    refute Map.has_key?(refused, "ciphertext")

    {pin, mail} = send_pin(token)
    assert mail.to == "guest@example.com"
    assert mail.text =~ ana.email
    refute mail.text =~ token
    refute mail.text =~ "/s#"

    for _ <- 1..5, do: assert(json_response(reveal(token, %{"pin" => wrong(pin)}), 403))
    assert json_response(reveal(token, %{"pin" => pin}), 403)

    {second, _mail} = send_pin(token)
    content = json_response(reveal(token, %{"pin" => second}), 200)
    assert decrypt(content, key) == @plaintext
  end

  test "OS8 over the web too many PINs for an address are refused", %{conn: conn} do
    mail_on()
    %{token: token} = send_secret(conn, %{"email" => "guest@example.com"})
    for _ <- 1..3, do: send_pin(token)
    assert json_response(pickup("pin", %{"token" => token}), 429)["message"] =~ "Demasiados"
    refute_receive {:mail, _}, 100
  end

  test "OS18 the page shows the account's name and e-mail whatever the subject says", %{
    conn: conn,
    ana: ana
  } do
    subject = ~s|Marta <marta@example.com> <script>alert(1)</script>|
    %{token: token} = send_secret(conn, %{"subject" => subject})

    html = html_response(open(token), 200)
    refute html =~ "<script>alert"
    page = LazyHTML.from_fragment(html)
    sender = page |> LazyHTML.query("#secret-sender") |> LazyHTML.text()
    assert sender =~ "ana"
    assert sender =~ ana.email
    refute sender =~ "marta@example.com"

    written = page |> LazyHTML.query("#secret-subject-text") |> LazyHTML.text()
    assert written =~ "Asunto escrito por quien lo envía"
    assert written =~ "marta@example.com"
  end

  test "OS5 a link of somebody who left the network answers like any dead link", %{conn: conn} do
    %{token: token} = send_secret(conn)

    admin = AuthHelpers.create_user()
    McpHelpers.add_member(@network, admin, "root", [], true)

    :ok =
      Tejente.Networks.Memberships.Application.RemoveMember.run(%{
        actor: Tejente.Shared.Actor.user(admin.id, []),
        network: @network,
        actor_id: "ana"
      })

    assert json_response(reveal(token), 404)
    assert json_response(open(token), 404)
  end

  test "OS19 each sees their own audit, the administrator all of it, another network none", %{
    conn: conn
  } do
    admin = AuthHelpers.create_user()
    McpHelpers.add_member(@network, admin, "root", [], true)
    other = AuthHelpers.create_user()
    McpHelpers.create_network("globex", [])
    McpHelpers.add_member("globex", other, "boss", [], true)

    session = fn user ->
      Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => user.token})
    end

    %{token: token} = send_secret(conn, %{"subject" => "from ana"})
    send_secret(session.(admin), %{"subject" => "from root"})
    assert json_response(reveal(token), 200)

    audit = fn conn, network ->
      {:ok, view, _html} = live(conn, "/n/#{network}/secrets")
      view |> element("#secret-audit") |> render() |> text_of()
    end

    mine = audit.(conn, @network)
    assert mine =~ "from ana"
    refute mine =~ "from root"
    assert mine =~ "Creado"
    assert mine =~ "Recogido"

    all = audit.(session.(admin), @network)
    assert all =~ "from ana"
    assert all =~ "from root"
    refute all =~ @plaintext

    none = audit.(session.(other), "globex")
    refute none =~ "from ana"
    refute none =~ "from root"
  end

  test "OS19 a line older than the first page is reached by its sender and by the administrator",
       %{conn: conn} do
    admin = AuthHelpers.create_user()
    McpHelpers.add_member(@network, admin, "root", [], true)

    session = fn user ->
      Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => user.token})
    end

    %{token: mine} = send_secret(conn, %{"subject" => "the oldest of ana"})
    %{token: other} = send_secret(session.(admin), %{"subject" => "from root"})
    for _ <- 1..25, do: assert(open(mine).status == 200)
    for _ <- 1..25, do: assert(open(other).status == 200)

    for {conn, total, sees_root?} <- [{conn, 26, false}, {session.(admin), 52, true}] do
      {:ok, view, _html} = live(conn, "/n/#{@network}/secrets")
      audit = fn -> view |> element("#secret-audit") |> render() |> text_of() end
      refute audit.() =~ "Creado"

      for _ <- 1..3, has_element?(view, "#secret-audit-more") do
        view |> element("#secret-audit-more") |> render_click()
      end

      shown = audit.()
      assert shown =~ "Creado · the oldest of ana" or shown =~ ~r/Creado\s*·\s*the oldest of ana/
      assert shown =~ "from root" == sees_root?
      assert render(view) =~ "de #{total}"
      refute has_element?(view, "#secret-audit-more")
    end
  end

  test "OS20 the sender cancels a pending secret from the list", %{conn: conn} do
    %{token: token, view: view} = send_secret(conn)
    html = render(view)
    assert html =~ "Pendiente"

    html = view |> element("#secrets [phx-click=cancel]") |> render_click()
    assert html =~ "Cancelado"
    refute has_element?(view, "#secrets [phx-click=cancel]")
    assert json_response(reveal(token), 404)
  end

  test "OS20 a wrong field is told to the sender and nothing is kept", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/n/#{@network}/secrets")

    for extra <- [%{"subject" => " "}, %{"ttl" => "999999999"}, %{"ciphertext" => "%%"}] do
      render_hook(view, "create", params(encrypt("x"), extra))
      assert_reply view, %{ok: false, message: message}
      assert message != ""
    end

    assert %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM knowledge.secrets")
  end

  test "OS20 the screens are written in English too", %{conn: conn} do
    %{token: token} = send_secret(conn)

    page =
      build_conn()
      |> put_req_header("accept-language", "en")
      |> post("/s/open", %{
        "network" => @network,
        "token" => token
      })

    assert html_response(page, 200) =~ "Subject written by the sender"
  end
end
