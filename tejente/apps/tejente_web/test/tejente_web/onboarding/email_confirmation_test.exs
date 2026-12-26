defmodule TejenteWeb.Onboarding.EmailConfirmationTest do
  # ON37, ON38: with mail configured, "Me, with another account" confirms the e-mail before the account exists.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Accounts.Users.Application.{FindUserIdByEmail, LogIn}
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{EmailCode, McpHelpers}

  @password "correct horse battery"
  @new "ana@tuempresa.com"
  @refusal "El código no es válido"

  defmodule FailingMail do
    @behaviour TejenteWeb.Mail
    @impl true
    def deliver(_message, _config), do: {:error, :mail_failed}
  end

  # what an adapter says when it breaks may carry the message, and with it the code
  defmodule RaisingMail do
    @behaviour TejenteWeb.Mail
    @impl true
    def deliver(message, _config), do: raise("could not send #{message.text}")
  end

  setup %{conn: conn} do
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)
    on_exit(fn -> put_mail(mail) end)
    put_mail(adapter: TejenteWeb.Test.MailCapture, public_url: "https://tejente.example.com")

    McpHelpers.create_network("estudio")
    {conn, user} = log_in(conn, ["instance_admin"])
    %{conn: conn, user: user}
  end

  defp put_mail(nil), do: Application.delete_env(:tejente_web, TejenteWeb.Mail)
  defp put_mail(value), do: Application.put_env(:tejente_web, TejenteWeb.Mail, value)

  defp admin(params),
    do: %{
      "who" => "me",
      "admin" =>
        Map.merge(
          %{
            "name" => "Ana Ruiz",
            "email" => @new,
            "password" => @password,
            "terms" => "true",
            "legal_shown" => TejenteWeb.Test.LegalHelpers.shown()
          },
          params
        )
    }

  defp submit(conn, params), do: post(conn, "/setup/administrator", admin(params))

  defp ask_code(conn, email),
    do: post(conn, "/setup/administrator/code", %{"who" => "me", "admin" => %{"email" => email}})

  defp user_id(email) do
    case FindUserIdByEmail.run(%{actor: Actor.system(), email: email}) do
      {:ok, id} -> id
      _ -> nil
    end
  end

  defp rows(sql), do: Tejente.Networks.Shared.Infrastructure.Repo.query!(sql).rows

  defp untouched(user) do
    assert rows("SELECT actor_id FROM networks.memberships") == []
    assert rows("SELECT email FROM networks.invitations") == []
    assert user_id(@new) == nil
    assert {:ok, _} = LogIn.run(%{email: user.email, password: user.password})
  end

  defp wrong(code), do: if(code == "000000", do: "000001", else: "000000")

  test "ON37 step 3 asks first for the e-mail alone", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/setup")

    assert has_element?(view, ~s(#setup-own[action="/setup/administrator/code"]))
    assert has_element?(view, "#own-email")
    refute has_element?(view, "#own-password")
    refute has_element?(view, "#own-name")
    refute has_element?(view, "#email-not-confirmed")
    assert has_element?(view, "#setup-other #other-email")
  end

  test "ON37 the code goes to the e-mail and the next page asks for the rest", %{
    conn: conn,
    user: user
  } do
    conn = ask_code(conn, " Ana@TuEmpresa.com ")
    html = html_response(conn, 200)

    assert_received {:mail, %{to: @new, subject: subject, text: text}}
    assert subject =~ "código"
    [code] = Regex.run(~r/\b\d{6}\b/, text)

    refute html =~ code
    assert html =~ @new

    for field <- ~w(own-code own-name own-password own-terms),
        do: assert(html =~ ~s(id="#{field}"))

    assert html =~ ~s(name="admin[email]" value="#{@new}")
    assert html =~ "Cambiar el correo"
    assert html =~ "Enviar otro código"
    assert html =~ "sudo tejente config set RESEND_API_KEY --clear"
    assert html =~ "sudo tejente restart"
    assert html =~ "de una en una"
    assert html =~ ~s(id="other-ways")
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    untouched(user)
  end

  test "ON37 with SMTP, the page of the code says how to remove the configuration of SMTP", %{
    conn: conn
  } do
    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: TejenteWeb.Mail.Smtp,
      host: "localhost",
      port: 1,
      tls: :starttls,
      from: "red@example.com",
      public_url: "https://tejente.example.com",
      variables: ~w(TEJENTE_SMTP_HOST TEJENTE_SMTP_USERNAME TEJENTE_SMTP_PASSWORD)
    )

    html =
      conn
      |> post("/setup/administrator/code", %{"who" => "me", "admin" => %{"email" => @new}})
      |> html_response(200)

    for name <-
          ~w(TEJENTE_SMTP_HOST TEJENTE_SMTP_USERNAME TEJENTE_SMTP_PASSWORD TEJENTE_MAIL_FROM) do
      assert html =~ "sudo tejente config set #{name} --clear"
    end

    refute html =~ "RESEND_API_KEY"
  end

  test "ON37 the right code creates the account and enters the network", %{conn: conn} do
    %{"code" => code} = sent = EmailCode.ask(conn, @new)
    conn = submit(conn, sent)

    assert redirected_to(conn) == "/n/estudio"
    assert user_id(@new)

    assert rows("SELECT actor_id, roles, admin FROM networks.memberships") ==
             [["ana-ruiz", ["role:admin"], true]]

    refute inspect(get_session(conn)) =~ code
  end

  test "ON37 without the right code nothing is created", %{conn: conn, user: user} do
    %{"request_id" => id, "code" => code} = EmailCode.ask(conn, @new)

    for params <- [
          # the first page skipped
          %{},
          %{"request_id" => id},
          %{"request_id" => id, "code" => wrong(code)},
          %{"request_id" => Ecto.UUID.generate(), "code" => code},
          %{"request_id" => %{"a" => "b"}, "code" => ["1"]},
          # the e-mail changed
          %{"request_id" => id, "code" => code, "email" => "eva@tuempresa.com"}
        ] do
      html = conn |> submit(params) |> html_response(422)
      refute html =~ @password
    end

    assert user_id("eva@tuempresa.com") == nil
    untouched(user)
  end

  test "ON38 wrong, used and fifth-failed codes get the same refusal", %{conn: conn, user: user} do
    %{"request_id" => id, "code" => code} = sent = EmailCode.ask(conn, @new)

    for _ <- 1..5 do
      assert conn |> submit(%{sent | "code" => wrong(code)}) |> html_response(422) =~ @refusal
    end

    assert conn |> submit(%{"request_id" => id, "code" => code}) |> html_response(422) =~ @refusal
    untouched(user)

    again = EmailCode.ask(conn, @new)
    assert conn |> submit(again) |> redirected_to() == "/n/estudio"
  end

  test "ON37 a refused name, password or terms spends no attempt", %{conn: conn} do
    sent = EmailCode.ask(conn, @new)

    for bad <- [
          %{"name" => " "},
          %{"password" => "short"},
          %{"password" => "short"},
          %{"terms" => "false"},
          %{"terms" => "false"},
          %{"name" => "a@b"}
        ] do
      html = conn |> submit(Map.merge(sent, bad)) |> html_response(422)
      # still the page of the code, with the request it had
      assert html =~ sent["request_id"]
      refute html =~ @refusal
    end

    assert conn |> submit(sent) |> redirected_to() == "/n/estudio"
  end

  test "LT13 published meanwhile: nothing is created, the code still works and the page asks again",
       %{conn: conn, user: user} do
    TejenteWeb.Test.OpenRegistrationHelpers.publish()
    sent = EmailCode.ask(conn, @new)
    old = TejenteWeb.Test.LegalHelpers.shown()
    TejenteWeb.Test.OpenRegistrationHelpers.publish(%{terms_en: "New terms."})

    html = conn |> submit(Map.put(sent, "legal_shown", old)) |> html_response(422)
    assert html =~ "Las condiciones han cambiado"
    assert html =~ sent["request_id"]
    refute html =~ @refusal
    untouched(user)

    again = Map.put(sent, "legal_shown", TejenteWeb.Test.LegalHelpers.shown_in(html))
    assert conn |> submit(again) |> redirected_to() == "/n/estudio"
    assert %{number: 2} = TejenteWeb.Test.LegalHelpers.accepted(@new)
  end

  test "ON37 the e-mail is judged before anything is sent", %{conn: conn, user: user} do
    other = create_user()

    for email <- ["ana", other.email, user.email, ""] do
      html = conn |> ask_code(email) |> html_response(422)
      assert html =~ ~s(id="own-email-error")
      refute_received {:mail, _}
    end
  end

  test "ON38 a fourth code in the hour is refused, and the page keeps the last one", %{conn: conn} do
    sent = for _ <- 1..3, do: EmailCode.ask(conn, @new)
    last = List.last(sent)

    conn2 =
      post(conn, "/setup/administrator/code", %{
        "who" => "me",
        "admin" => %{"email" => @new, "request_id" => last["request_id"]}
      })

    html = html_response(conn2, 429)
    assert html =~ "Se han pedido demasiados códigos"
    assert html =~ last["request_id"]
    refute_received {:mail, _}
    assert conn |> submit(last) |> redirected_to() == "/n/estudio"
  end

  test "ON37 when the code cannot be sent the page says how to go on", %{conn: conn, user: user} do
    put_mail(adapter: FailingMail, public_url: "https://tejente.example.com")

    html = conn |> ask_code(@new) |> html_response(200)

    assert html =~ "No se ha podido enviar el código"
    assert html =~ "sudo tejente config set RESEND_API_KEY --clear"
    untouched(user)
  end

  test "ON37 the code and the password are in no log, address, cookie or event", %{conn: conn} do
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    {{code, conn2}, log} =
      with_log(fn ->
        %{"code" => code} = sent = EmailCode.ask(conn, @new)
        {code, submit(conn, sent)}
      end)

    assert log =~ "/setup/administrator/code"
    assert log =~ "[FILTERED]"
    refute log =~ @password
    refute log =~ ~r/(?<![0-9a-f-])#{code}(?![0-9a-f-])/
    refute redirected_to(conn2) =~ code
    refute inspect(get_session(conn2)) =~ code
    refute inspect(conn2.resp_cookies) =~ code

    events =
      Tejente.Accounts.Shared.Infrastructure.Repo.query!(
        "SELECT payload::text FROM accounts.domain_events"
      ).rows

    refute inspect(events) =~ code
    refute inspect(events) =~ @password
  end

  test "ON37 ON16 asking for a code is refused to other accounts" do
    assert redirected_to(ask_code(build_conn(), @new)) == "/log-in"
    {conn, _} = log_in(build_conn(), ["operator"])
    assert redirected_to(ask_code(conn, @new)) == "/"
    refute_received {:mail, _}
  end

  test "ON37 ON14 without mail Me works as before and says the e-mail is not confirmed", %{
    conn: conn
  } do
    put_mail(adapter: TejenteWeb.Mail.None)
    {:ok, view, _html} = live(conn, "/setup")

    assert has_element?(view, ~s(#setup-own[action="/setup/administrator"] #own-password))
    assert has_element?(view, "#email-not-confirmed", "no se confirma")
    assert has_element?(view, "#email-not-confirmed", "contraseña")

    # there is no code to ask for
    assert conn |> ask_code(@new) |> redirected_to() == "/setup"
    assert conn |> submit(%{}) |> redirected_to() == "/n/estudio"
  end

  test "ON37 an adapter that raises gives the page of an unsent code, logging only its kind", %{
    conn: conn,
    user: user
  } do
    put_mail(adapter: RaisingMail, public_url: "https://tejente.example.com")

    {conn, log} = with_log(fn -> ask_code(conn, @new) end)

    assert html_response(conn, 200) =~ "No se ha podido enviar el código"
    assert log =~ "RuntimeError"
    refute log =~ "could not send"
    refute log =~ ~r/\b\d{6}\b/
    untouched(user)
  end

  # what the page of the code sends back, besides what the person types
  defp page_fields(conn) do
    for [_, name, value] <-
          Regex.scan(
            ~r/name="admin\[(email|request_id|sent)\]" value="([^"]*)"/,
            conn.resp_body
          ),
        into: %{},
        do: {name, value}
  end

  test "ON37 the page never says a code was sent when it was not", %{conn: conn} do
    put_mail(adapter: FailingMail, public_url: "https://tejente.example.com")
    first = ask_code(conn, @new)
    fields = page_fields(first)

    refused = submit(conn, Map.merge(fields, %{"password" => "short", "code" => "000000"}))
    wrong_code = submit(conn, Map.put(fields, "code", "000000"))

    for _ <- 1..2, do: ask_code(conn, @new)

    limited =
      post(conn, "/setup/administrator/code", %{"who" => "me", "admin" => fields})

    for {page, status} <- [{first, 200}, {refused, 422}, {wrong_code, 422}, {limited, 429}] do
      html = html_response(page, status)
      assert html =~ "No se ha podido enviar el código"
      refute html =~ "Hemos enviado"
    end
  end

  test "ON37 a code that was sent is still said to be sent after a refused field", %{conn: conn} do
    fields = conn |> ask_code(@new) |> page_fields()

    html =
      conn
      |> submit(Map.merge(fields, %{"password" => "short", "code" => "000000"}))
      |> html_response(422)

    assert html =~ "Hemos enviado"
    refute html =~ "No se ha podido enviar el código"
  end

  test "ON37 ON1 changing the language on the page of the code keeps the code usable", %{
    conn: conn
  } do
    page = ask_code(conn, @new)
    fields = page_fields(page)
    assert_received {:mail, %{text: text}}
    [code] = Regex.run(~r/\b\d{6}\b/, text)

    assert page.resp_body =~ ~s(name="return_to" value="/setup/administrator/code")

    switched =
      post(recycle(page), "/language", %{
        "locale" => "en",
        "return_to" => "/setup/administrator/code"
      })

    back = get(recycle(switched), redirected_to(switched))
    html = html_response(back, 200)

    assert html =~ "Confirm your e-mail"
    assert html =~ "We have sent"
    assert page_fields(back) == fields
    refute html =~ code
    refute inspect(get_session(back)) =~ code
    assert get_resp_header(back, "cache-control") == ["no-store"]

    done = submit(recycle(back), Map.put(fields, "code", code))
    assert redirected_to(done) == "/n/estudio"
  end

  test "ON37 without a code asked for, its page leads to step 3", %{conn: conn} do
    assert conn |> get("/setup/administrator/code") |> redirected_to() == "/setup"
  end
end
