defmodule TejenteWeb.SecretRequestsTest do
  # Requested secrets over the web (OS21-OS31, ADR-104): the requester's screen, the public paste page and
  # what must never reach the database or a log.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, Repo}
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @network "estudio"
  @plaintext "correct-horse BatteryStaple 93!x"
  @subject "Password of the site router"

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
    McpHelpers.use_disk_vault()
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

  defp no_vault_key, do: Application.put_env(:tejente_knowledge, DiskVault, dir: "unused")

  defp request(conn, extra \\ %{}) do
    {:ok, view, _html} = live(conn, "/n/#{@network}/secrets")

    params =
      Map.merge(%{"subject" => @subject, "ttl" => "86400", "email" => ""}, extra)

    render_hook(view, "request", params)
    assert_reply view, %{ok: true, link: link}
    [base, fragment] = String.split(link, "#")
    assert String.ends_with?(base, "/s/paste")
    [@network, token] = String.split(fragment, ".")
    %{token: token, link: link, view: view}
  end

  defp paste_post(path, body) do
    post(build_conn(), "/s/paste/" <> path, Map.put_new(body, "network", @network))
  end

  defp open(token), do: paste_post("open", %{"token" => token})

  defp submit(token, extra \\ %{}),
    do: paste_post("submit", Map.merge(%{"token" => token, "secret_value" => @plaintext}, extra))

  defp send_pin(token) do
    assert json_response(paste_post("pin", %{"token" => token}), 200)
    assert_receive {:mail, message}, 2000
    [_, pin] = Regex.run(~r/\b(\d{6})\b/, message.text)
    {pin, message}
  end

  defp wrong(pin), do: if(pin == "000000", do: "000001", else: "000000")

  defp id_of(state) do
    %{rows: [[id]]} =
      Repo.query!("SELECT id FROM knowledge.secret_requests WHERE state = $1", [state])

    id
  end

  defp reveal(view, id) do
    render_hook(view, "reveal", %{"id" => id})
    assert_reply view, reply
    reply
  end

  defp screen(conn) do
    {:ok, view, html} = live(conn, "/n/#{@network}/secrets")
    {view, html}
  end

  defp text_of(html), do: html |> LazyHTML.from_fragment() |> LazyHTML.text()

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
      URI.encode_www_form(secret),
      Base.encode64(secret),
      Base.encode64(secret, padding: false),
      Base.url_encode64(secret, padding: false),
      Base.encode16(secret),
      Base.encode16(secret, case: :lower),
      inspect(:binary.bin_to_list(secret), limit: :infinity)
    ]
  end

  test "OS21 a member asks for a secret on the web and gets the paste link once", %{conn: conn} do
    %{token: token, view: view} = request(conn)
    assert byte_size(token) == 43
    html = render(view)
    assert html =~ @subject
    assert html =~ "Esperando"
    refute html =~ token

    {_view, again} = screen(conn)
    refute again =~ token
    # without mail the screen says whoever has the link can paste
    assert again =~ "cualquiera que tenga el enlace puede pegar"
  end

  test "OS22 OS31 the paste page shows who asks from the account, and marks the subject", %{
    conn: conn,
    ana: ana
  } do
    subject = ~s|Marta <marta@example.com> <script>alert(1)</script>|
    %{token: token} = request(conn, %{"subject" => subject})

    page = get(build_conn(), "/s/paste")
    assert html_response(page, 200) =~ "id=\"paste\""

    for _ <- 1..2 do
      html = html_response(open(token), 200)
      refute html =~ "<script>alert"
      parsed = LazyHTML.from_fragment(html)
      who = parsed |> LazyHTML.query("#secret-requester") |> LazyHTML.text()
      assert who =~ "ana"
      assert who =~ ana.email
      refute who =~ "marta@example.com"

      written = parsed |> LazyHTML.query("#secret-subject-text") |> LazyHTML.text()
      assert written =~ "Asunto escrito por quien lo pide"
      assert written =~ "marta@example.com"

      shown = text_of(html)
      assert shown =~ @network
      # the server can read it, and there is no PIN: both said
      assert shown =~ "el servidor puede leerlo"
      assert shown =~ "cualquiera que tenga el enlace"
      assert shown =~ "no está verificada"
      refute shown =~ "agente"
    end

    assert json_response(submit(token), 200)
  end

  test "OS31 the paste endpoints are closed to caches, referrers, other scripts and forged posts",
       %{conn: conn} do
    %{token: token} = request(conn)

    for conn <- [get(build_conn(), "/s/paste"), open(token), submit("nope")] do
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
      assert get_resp_header(conn, "x-robots-tag") == ["noindex, nofollow"]
      assert [csp] = get_resp_header(conn, "content-security-policy")
      assert csp =~ "default-src 'none'"
      assert csp =~ "script-src 'self';"
      refute csp =~ "unsafe"
    end

    html = html_response(get(build_conn(), "/s/paste"), 200)
    assert html =~ "/assets/js/paste.js"
    refute html =~ "app.js"
    refute html =~ "data-phx"

    assert_error_sent 403, fn ->
      build_conn()
      |> Plug.Test.init_test_session(%{})
      |> Map.update!(:private, &Map.delete(&1, :plug_skip_csrf_protection))
      |> post("/s/paste/submit", %{
        "network" => @network,
        "token" => token,
        "secret_value" => "x"
      })
    end

    assert json_response(submit(token), 200)
  end

  test "OS23 with mail a paste without the right PIN stores nothing and keeps the request", %{
    conn: conn,
    ana: ana
  } do
    mail_on()
    %{token: token} = request(conn, %{"email" => "guest@example.com"})

    shown = text_of(html_response(open(token), 200))
    assert shown =~ "PIN"
    refute shown =~ "no está verificada"

    assert json_response(submit(token), 403)
    {pin, mail} = send_pin(token)
    assert mail.to == "guest@example.com"
    assert mail.text =~ ana.email
    refute mail.text =~ token
    refute mail.text =~ "/s/paste"
    refute mail.text =~ @subject

    assert json_response(submit(token, %{"pin" => wrong(pin)}), 403)

    assert %{rows: [["waiting", nil]]} =
             Repo.query!("SELECT state, ciphertext FROM knowledge.secret_requests")

    assert json_response(submit(token, %{"pin" => pin}), 200)
  end

  test "OS28 the requester is told on the screen and by mail, without content or link", %{
    conn: conn,
    ana: ana
  } do
    mail_on()
    %{token: token, view: view} = request(conn, %{"email" => "guest@example.com"})
    {pin, _} = send_pin(token)
    assert json_response(submit(token, %{"pin" => pin}), 200)

    assert_receive {:mail, told}, 2000
    assert told.to == ana.email

    for form <- [token, @plaintext, "/s/paste", "#estudio"] do
      refute told.text =~ form
      refute told.html =~ form
    end

    # the open screen refreshes by itself
    assert render(view) =~ "Pegado"
  end

  test "OS24 one paste: of two at once only one is stored, and the other learns nothing", %{
    conn: conn
  } do
    %{token: token} = request(conn)

    results =
      1..6
      |> Enum.map(fn n -> Task.async(fn -> submit(token, %{"secret_value" => "v#{n}"}) end) end)
      |> Task.await_many()

    assert Enum.sort(Enum.map(results, & &1.status)) == [200, 404, 404, 404, 404, 404]
    dead = submit("unknown")

    for conn <- results, conn.status == 404 do
      assert conn.resp_body == dead.resp_body
    end
  end

  test "OS24 used, cancelled, expired and unknown paste links answer the same", %{conn: conn} do
    mail_on()
    extra = %{"email" => "guest@example.com"}
    %{token: used} = request(conn, extra)
    {pin, _} = send_pin(used)
    assert json_response(submit(used, %{"pin" => pin}), 200)

    %{token: cancelled, view: view} = request(conn, extra)
    render_hook(view, "cancel", %{"id" => id_of("waiting")})

    %{token: expired} = request(conn, Map.put(extra, "ttl", "60"))

    Repo.query!(
      "UPDATE knowledge.secret_requests SET expires_at = now() - interval '1 second' WHERE state = 'waiting'"
    )

    for path <- ~w(open pin submit) do
      answers =
        for token <- [used, cancelled, expired, "unknown", ""] do
          conn = paste_post(path, %{"token" => token, "secret_value" => "x"})
          {conn.status, conn.resp_body}
        end

      assert [{404, _}] = Enum.uniq(answers), path
    end

    # a paste link is not a pickup link
    assert post(build_conn(), "/s/open", %{"network" => @network, "token" => used}).status == 404
  end

  test "OS26 the requester reveals it once on the web and nothing is left", %{conn: conn} do
    %{token: token, view: view} = request(conn)
    assert json_response(submit(token), 200)
    id = id_of("pasted")

    # opening the screen consumes nothing
    {_other, html} = screen(conn)
    refute html =~ @plaintext
    assert %{rows: [["pasted"]]} = Repo.query!("SELECT state FROM knowledge.secret_requests")

    assert %{ok: true, content: @plaintext} = reveal(view, id)
    refute render(view) =~ @plaintext
    assert %{ok: false} = reveal(view, id)

    assert %{rows: [["revealed", nil, nil, nil]]} =
             Repo.query!(
               "SELECT state, ciphertext, iv, token_hash FROM knowledge.secret_requests"
             )
  end

  test "OS26 the answer says which request it is, one by one", %{conn: conn} do
    router = request(conn, %{"subject" => "The router"})
    mail = request(conn, %{"subject" => ~s(The "mail" <b>box</b>)})
    assert json_response(submit(router.token, %{"secret_value" => "router text"}), 200)
    assert json_response(submit(mail.token, %{"secret_value" => "mail text"}), 200)

    {view, _} = screen(conn)
    assert has_element?(view, "#secret-reveal [data-role=revealed] [data-role=title]")

    ids =
      "SELECT id FROM knowledge.secret_requests ORDER BY seq"
      |> Repo.query!()
      |> Map.fetch!(:rows)
      |> List.flatten()

    assert [%{title: first, content: "router text"}, %{title: second, content: "mail text"}] =
             Enum.map(ids, &reveal(view, &1))

    assert first == "El secreto de «The router»"
    assert second == ~s(El secreto de «The "mail" <b>box</b>»)
  end

  test "OS26 the text is answered even when reading the screen again fails", %{conn: conn} do
    # the screen dies on the reload, after answering
    Process.flag(:trap_exit, true)
    %{token: token, view: view} = request(conn)
    assert json_response(submit(token), 200)
    id = id_of("pasted")
    # the refresh the paste caused is done before anything is broken
    assert render(view) =~ "Pegado"
    # the reveal does not read this table, the reload of the screen does
    Repo.query!("ALTER TABLE knowledge.secrets RENAME TO secrets_away")

    capture_log(fn ->
      # the screen may die before the test client has rendered: the answer to the click is already sent
      try do
        render_hook(view, "reveal", %{"id" => id})
      catch
        :exit, _ -> :ok
      end

      assert_reply view, %{ok: true, content: @plaintext}
      assert_receive {:EXIT, _, _}, 2000
    end)
  end

  test "OS26 another member, the administrator and who left cannot reveal it", %{conn: conn} do
    admin = AuthHelpers.create_user()
    McpHelpers.add_member(@network, admin, "root", [], true)
    %{token: token} = request(conn)
    assert json_response(submit(token), 200)
    id = id_of("pasted")

    for user <- [admin, Process.get({WebHelpers, :users, @network})["marta"]] do
      other = Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => user.token})
      {view, html} = screen(other)
      refute has_element?(view, "#secret-requests [data-reveal]")
      refute text_of(view |> element("#secret-requests") |> render()) =~ @subject
      refute html =~ @plaintext
      assert %{ok: false} = reply = reveal(view, id)
      refute inspect(reply) =~ @plaintext
    end

    :ok =
      Tejente.Networks.Memberships.Application.RemoveMember.run(%{
        actor: Tejente.Shared.Actor.user(admin.id, []),
        network: @network,
        actor_id: "ana"
      })

    assert {:error, {:redirect, %{to: "/networks"}}} = live(conn, "/n/#{@network}/secrets")
  end

  test "OS26 no API key reaches the reveal: the screen takes a signed-in session only", %{
    conn: conn,
    ana: ana
  } do
    %{token: token} = request(conn)
    assert json_response(submit(token), 200)

    keyed =
      AuthHelpers.with_api_key_of(
        build_conn(),
        ana,
        ~w(knowledge.secret.read knowledge.secret.write),
        @network
      )

    assert {:error, {:redirect, %{to: "/log-in" <> _}}} =
             live(keyed, "/n/#{@network}/secrets")

    assert %{rows: [["pasted"]]} = Repo.query!("SELECT state FROM knowledge.secret_requests")

    # and no route outside the signed-in screens reveals
    reveals =
      for %{path: path, verb: verb} <- TejenteWeb.Router.__routes__(),
          path =~ "reveal",
          do: {verb, path}

    assert reveals == [{:post, "/s/reveal"}]
  end

  test "OS25 without a vault key the request is refused and a paste stores nothing", %{
    conn: conn
  } do
    %{token: token, view: view} = request(conn)
    previous = Application.get_env(:tejente_knowledge, DiskVault)
    no_vault_key()

    render_hook(view, "request", %{"subject" => "another", "ttl" => "3600", "email" => ""})
    assert_reply view, %{ok: false, message: message}
    assert message =~ "clave"

    assert json_response(submit(token), 503)

    assert %{rows: [["waiting", nil]]} =
             Repo.query!("SELECT state, ciphertext FROM knowledge.secret_requests")

    Application.put_env(:tejente_knowledge, DiskVault, previous)
    assert json_response(submit(token), 200)
  end

  test "OS25 a bad text is told and the request remains", %{conn: conn} do
    %{token: token} = request(conn)

    for bad <- ["", String.duplicate("a", 10_241), nil, %{"a" => "b"}] do
      assert json_response(submit(token, %{"secret_value" => bad}), 422)["message"] =~ "10 KB"
    end

    assert json_response(submit(token), 200)
  end

  test "OS30 neither the database nor the logs of a whole exchange hold the text or the token", %{
    conn: conn
  } do
    mail_on()
    level = Logger.level()
    on_exit(fn -> Logger.configure(level: level) end)

    {exchange, log} =
      with_log(fn ->
        Logger.configure(level: :debug)
        sent = request(conn, %{"email" => "guest@example.com"})
        get(build_conn(), "/s/paste")
        assert html_response(open(sent.token), 200)
        {pin, _} = send_pin(sent.token)
        assert json_response(submit(sent.token, %{"pin" => wrong(pin)}), 403)
        assert json_response(submit(sent.token, %{"pin" => pin}), 200)
        assert json_response(submit(sent.token, %{"pin" => pin}), 404)
        assert_receive {:mail, _told}, 2000
        database = dump()
        assert %{ok: true, content: @plaintext} = reveal(sent.view, id_of("pasted"))
        Logger.configure(level: level)
        Map.merge(sent, %{pin: pin, database: database})
      end)

    assert log =~ "knowledge.secret_requests"
    assert log =~ "/s/paste/submit"
    assert log =~ "[FILTERED]"
    assert exchange.database =~ @subject

    for secret <- [@plaintext, exchange.token],
        form <- forms_of(secret) do
      refute log =~ form
      refute exchange.database =~ form
      refute dump() =~ form
    end

    refute log =~ exchange.pin
  end

  test "OS29 the screen's audit names requested and pasted, and whether it was verified", %{
    conn: conn
  } do
    %{token: token} = request(conn, %{"email" => "guest@example.com"})
    assert json_response(submit(token), 200)

    {view, _} = screen(conn)
    audit = view |> element("#secret-audit") |> render() |> text_of()
    assert audit =~ "Pedido"
    assert audit =~ "Pegado"
    assert audit =~ "guest@example.com"
    assert audit =~ "sin verificar"
    assert audit =~ "pedido por ana"
    refute audit =~ @plaintext
  end

  defp audited do
    %{rows: rows} = Repo.query!("SELECT action FROM knowledge.secret_audit ORDER BY seq")
    List.flatten(rows)
  end

  test "OS29 one opening and one paste are three lines of the audit", %{conn: conn} do
    %{token: token} = request(conn)
    assert html_response(open(token), 200)
    assert json_response(submit(token), 200)
    assert audited() == ~w(requested opened pasted)
  end

  test "OS29 a paste with a wrong PIN adds only its own line", %{conn: conn} do
    mail_on()
    %{token: token} = request(conn, %{"email" => "guest@example.com"})
    assert html_response(open(token), 200)
    {pin, _} = send_pin(token)
    assert json_response(submit(token, %{"pin" => wrong(pin)}), 403)
    assert audited() == ~w(requested opened pin_failed)
  end

  test "OS31 the screens are written in English too", %{conn: conn} do
    %{token: token} = request(conn)

    page =
      build_conn()
      |> put_req_header("accept-language", "en")
      |> post("/s/paste/open", %{"network" => @network, "token" => token})

    assert html_response(page, 200) =~ "Subject written by the requester"
  end
end
