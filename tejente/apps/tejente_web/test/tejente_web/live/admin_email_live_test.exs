defmodule TejenteWeb.AdminEmailLiveTest do
  # ML4: the state of the mail of the instance, and its test.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Accounts.Users.Application.RevokeRole
  alias TejenteWeb.Mail
  alias TejenteWeb.Test.{FakeSmtp, McpHelpers}

  @path "/admin/settings/email"
  @key "re_SECRET_KEY_123"
  @user "smtp-SECRET-USER"
  @password "smtp-SECRET-PASSWORD"

  setup %{conn: conn} do
    before = Application.get_env(:tejente_web, Mail)

    on_exit(fn ->
      if before,
        do: Application.put_env(:tejente_web, Mail, before),
        else: Application.delete_env(:tejente_web, Mail)
    end)

    {conn, user} = log_in(conn, ["instance_admin"])
    # the test environment speaks Spanish by default
    %{conn: put_req_header(conn, "accept-language", "en"), user: user}
  end

  defp put_mail(config), do: Application.put_env(:tejente_web, Mail, config)

  defp resend(post) do
    put_mail(
      adapter: TejenteWeb.Mail.Resend,
      api_key: @key,
      from: "Tejente <mail@tejente.example.com>",
      public_url: "https://tejente.example.com",
      post: post
    )
  end

  defp smtp(overrides \\ []) do
    put_mail(
      Keyword.merge(
        [
          adapter: TejenteWeb.Mail.Smtp,
          host: "smtp.example.com",
          port: 2525,
          tls: :starttls,
          username: @user,
          password: @password,
          from: "mail@tejente.example.com",
          public_url: "https://tejente.example.com",
          variables: ~w(TEJENTE_SMTP_HOST TEJENTE_SMTP_PORT TEJENTE_SMTP_USERNAME)
        ],
        overrides
      )
    )
  end

  defp capture do
    put_mail(
      adapter: TejenteWeb.Test.MailCapture,
      notify: self(),
      from: "mail@tejente.example.com",
      public_url: "https://tejente.example.com"
    )
  end

  defp send_test(view, params \\ %{}) do
    render_click(view, "test", params)
    render_async(view, 30_000)
  end

  defp no_secrets(html) do
    for secret <- [@key, @user, @password], do: refute(html =~ secret)
    html
  end

  test "ML4 without mail it says so, gives the commands of both ways and offers no test", %{
    conn: conn
  } do
    put_mail(adapter: TejenteWeb.Mail.None)
    {:ok, view, html} = live(conn, @path)

    assert has_element?(view, "#mail-provider", "None")
    assert has_element?(view, "#mail-state", "Not configured")
    refute has_element?(view, "#send-test")

    for command <- [
          "sudo tejente config set RESEND_API_KEY",
          "sudo tejente config set TEJENTE_SMTP_HOST",
          "sudo tejente config set TEJENTE_MAIL_FROM",
          "sudo tejente restart"
        ] do
      assert html =~ command, command
    end

    refute html =~ "--clear"

    # ON40: the commands only exist with the install script
    assert has_element?(view, "#commands #other-ways a[href*='ENVIRONMENT.md']")

    # a forged event sends nothing
    render_click(view, "test", %{})
    html = render_async(view)
    refute_received {:mail, _}
    assert html =~ "Mail is not configured"
  end

  test "ML4 Resend: provider, sender and that the key is set, never the key", %{conn: conn} do
    resend(fn _, _, _ -> {:ok, 200, ""} end)
    {:ok, view, html} = live(conn, @path)

    assert has_element?(view, "#mail-provider", "Resend")
    assert has_element?(view, "#mail-state", "Configured")
    assert has_element?(view, "#mail-from", "mail@tejente.example.com")
    assert has_element?(view, "#mail-key", "Set")
    refute has_element?(view, "#mail-server")

    assert html =~ "sudo tejente config set RESEND_API_KEY --clear"
    assert html =~ "sudo tejente config set TEJENTE_MAIL_FROM --clear"
    assert html =~ "sudo tejente config set TEJENTE_SMTP_HOST"
    no_secrets(html)
    no_secrets(send_test(view))
  end

  test "ML4 SMTP: server and port, and that user and password are set, never their value", %{
    conn: conn
  } do
    smtp()
    {:ok, view, html} = live(conn, @path)

    assert has_element?(view, "#mail-provider", "SMTP")
    assert has_element?(view, "#mail-server", "smtp.example.com")
    assert has_element?(view, "#mail-port", "2525")
    assert has_element?(view, "#mail-user", "Set")
    assert has_element?(view, "#mail-password", "Set")

    assert html =~ "sudo tejente config set TEJENTE_SMTP_PORT --clear"
    assert html =~ "sudo tejente config set RESEND_API_KEY"
    no_secrets(html)

    smtp(username: nil, password: nil)
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#mail-user", "Not set")
    assert has_element?(view, "#mail-password", "Not set")
  end

  test "ML4 the console adapter of development is named", %{conn: conn} do
    put_mail(adapter: TejenteWeb.Mail.Console, from: "dev@localhost")
    {:ok, view, _} = live(conn, @path)

    assert has_element?(view, "#mail-provider", "Server log (development)")
    assert has_element?(view, "#send-test")
  end

  test "ML4 the test goes only to the address of the account, also with a forged event", %{
    conn: conn,
    user: user
  } do
    capture()
    {:ok, view, _} = live(conn, @path)

    html =
      send_test(view, %{"to" => "evil@example.com", "email" => "evil@example.com"})

    assert_received {:mail, %{to: to} = message}
    assert to == user.email
    refute inspect(message) =~ "evil@example.com"
    refute_received {:mail, _}
    assert html =~ "accepted by the server"
    assert html =~ "look at your inbox"
  end

  test "ML4 the sixth test of an account in an hour is refused", %{conn: conn} do
    capture()
    {:ok, view, _} = live(conn, @path)

    for _ <- 1..5 do
      assert send_test(view) =~ "accepted by the server"
      assert_received {:mail, _}
    end

    assert send_test(view) =~ "Too many tests"
    refute_received {:mail, _}

    # nor from a new page, but another account is not affected
    {:ok, again, _} = live(conn, @path)
    assert send_test(again) =~ "Too many tests"
    refute_received {:mail, _}

    {other, _} = log_in(put_req_header(build_conn(), "accept-language", "en"), ["instance_admin"])
    {:ok, theirs, _} = live(other, @path)
    assert send_test(theirs) =~ "accepted by the server"
  end

  test "ML4 the permission is asked again on every test", %{conn: conn, user: user} do
    capture()
    {:ok, view, _} = live(conn, @path)

    :ok =
      RevokeRole.run(%{
        user_id: user.id,
        role: "instance_admin",
        actor: Tejente.Shared.Actor.system()
      })

    assert {:error, {:redirect, %{to: "/"}}} = render_click(view, "test", %{})
    refute_received {:mail, _}
  end

  for {status, reason} <- [
        {401, "The key was refused"},
        {403, "The key was refused"},
        {422, "The sender or your address was refused"},
        {500, "It failed for another reason"}
      ] do
    test "ML4 Resend answering #{status} shows its reason without text of the server", %{
      conn: conn
    } do
      status = unquote(status)
      resend(fn _, _, _ -> {:ok, status, "SERVER-TEXT " <> @key} end)
      {:ok, view, _} = live(conn, @path)

      capture_log(fn ->
        html = send_test(view)
        assert html =~ unquote(reason)
        refute html =~ "SERVER-TEXT"
        refute html =~ "accepted by the server"
        no_secrets(html)
      end)
    end
  end

  test "ML4 a transport failure and a crash of Resend show a reason and nothing else", %{
    conn: conn
  } do
    for {post, reason} <- [
          {fn _, _, _ -> {:error, :timeout} end, "did not answer in time"},
          {fn _, _, _ -> {:error, {:failed_connect, "SERVER-TEXT"}} end, "Cannot connect"},
          {fn _, _, _ -> raise "SERVER-TEXT " <> @key end, "It failed for another reason"}
        ] do
      resend(post)
      {:ok, view, _} = live(conn, @path)

      log =
        capture_log(fn ->
          html = send_test(view)
          assert html =~ reason
          refute html =~ "SERVER-TEXT"
          no_secrets(html)
        end)

      refute log =~ @key
    end
  end

  test "ML4 SMTP that cannot be reached says what to check", %{conn: conn} do
    {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(socket)
    :ok = :gen_tcp.close(socket)
    smtp(host: "127.0.0.1", port: port)
    {:ok, view, _} = live(conn, @path)

    log =
      capture_log(fn ->
        html = send_test(view)
        assert html =~ "Cannot connect"
        assert html =~ "TEJENTE_SMTP_HOST"
        no_secrets(html)
      end)

    refute log =~ @password
  end

  for {name, server, reason, check} <- [
        {"a server without STARTTLS", [starttls: false], "could not be encrypted",
         "TEJENTE_SMTP_TLS"},
        {"refused credentials", [refuse: :auth], "The user or the password was refused",
         "TEJENTE_SMTP_PASSWORD"},
        {"a refused recipient", [refuse: :rcpt], "The sender or your address was refused",
         "TEJENTE_MAIL_FROM"},
        {"a silent server", [silent: true], "did not answer in time", "TEJENTE_SMTP_PORT"}
      ] do
    test "ML4 SMTP with #{name} shows its reason without text of the server", %{conn: conn} do
      certs = FakeSmtp.certificates()
      server = FakeSmtp.start([mode: :starttls, certs: certs] ++ unquote(server))
      smtp(host: "localhost", port: server.port, ssl: certs.client, timeout: 1_000)
      {:ok, view, _} = live(conn, @path)

      log =
        capture_log(fn ->
          html = send_test(view)
          assert html =~ unquote(reason)
          assert html =~ unquote(check)
          refute html =~ "SERVER-SAYS-SOMETHING"
          refute html =~ "accepted by the server"
          no_secrets(html)
        end)

      refute log =~ @password
    end
  end

  # `config set` asks for its value in the terminal: a pasted block would give it the next command
  for {name, configure} <- [none: :none, resend: :resend, smtp: :smtp] do
    test "ML4 with #{name} every command is copied alone", %{conn: conn} do
      case unquote(configure) do
        :none -> put_mail(adapter: TejenteWeb.Mail.None)
        :resend -> resend(fn _, _, _ -> {:ok, 200, ""} end)
        :smtp -> smtp()
      end

      {:ok, view, html} = live(conn, @path)

      commands =
        view
        |> element("#commands")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("code")

      ids = LazyHTML.attribute(commands, "id")
      assert length(ids) > 3
      assert length(ids) == Enum.count(commands)

      for id <- ids do
        text = view |> element("#" <> id) |> render() |> LazyHTML.from_fragment()
        text = LazyHTML.text(text)
        assert text =~ ~r/\Asudo tejente [^\n]+\z/, inspect(text)
        refute text |> String.replace_prefix("sudo ", "") =~ "sudo"

        assert has_element?(view, ~s(button#copy-#{id}[aria-label="Copy: #{text}"]))
        assert view |> element("#copy-" <> id) |> render() =~ "#" <> id
      end

      assert html =~ "one at a time"
    end
  end

  test "ML4 no event changes the configuration and the page has no field", %{conn: conn} do
    smtp()
    {:ok, view, html} = live(conn, @path)
    config = Application.get_env(:tejente_web, Mail)

    main = html |> String.split("<main") |> Enum.at(1) |> String.split("</main>") |> hd()

    for tag <- ["<input", "<select", "<textarea", "<form", "phx-change", "phx-submit"] do
      refute main =~ tag, tag
    end

    assert main |> String.split("phx-click=\"test\"") |> length() == 2

    for event <- ~w(save set update remove) do
      Process.flag(:trap_exit, true)
      {:ok, view, _} = live(conn, @path)

      capture_log(fn ->
        catch_exit(render_click(view, event, %{"host" => "evil.example.com"}))
      end)
    end

    assert Application.get_env(:tejente_web, Mail) == config
    assert render(view) =~ "smtp.example.com"
  end

  test "ML4 it says networks may have their own mail and never which", %{conn: conn} do
    put_mail(adapter: TejenteWeb.Mail.None)
    {:ok, view, _} = live(conn, @path)
    before = view |> element("#network-mail-note") |> render()
    assert before =~ "may send their own mail"
    assert before =~ "not seen from here"

    McpHelpers.create_network("estudio-secreto")
    {:ok, view, html} = live(conn, @path)
    assert view |> element("#network-mail-note") |> render() == before
    refute html =~ "estudio-secreto"
  end

  test "ML4 the page is in Spanish too", %{conn: conn} do
    smtp()
    conn = delete_req_header(conn, "accept-language")
    {:ok, _, html} = live(conn, @path)

    for text <- [
          "Correo",
          "Proveedor",
          "Remitente",
          "Enviar un correo de prueba",
          "Cambiar de proveedor",
          "Las redes pueden"
        ] do
      assert html =~ text, text
    end
  end
end
