defmodule TejenteWeb.Onboarding.TestMailTest do
  # ON39: with mail configured, the system check sends a real mail to the instance account.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.SetupFakes

  defmodule Refused do
    @behaviour TejenteWeb.Mail
    @impl true
    def deliver(message, config) do
      send(config[:notify], {:mail, message})
      {:error, :mail_failed}
    end
  end

  defmodule Raising do
    @behaviour TejenteWeb.Mail
    @impl true
    def deliver(_message, config), do: raise("provider said #{config[:api_key]}")
  end

  setup %{conn: conn} do
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)
    SetupFakes.use!()

    on_exit(fn ->
      if mail,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, mail),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)

    use_mail(TejenteWeb.Test.MailCapture)
    {conn, user} = log_in(conn, ["instance_admin"])
    %{conn: conn, user: user}
  end

  defp use_mail(adapter),
    do:
      Application.put_env(:tejente_web, TejenteWeb.Mail,
        adapter: adapter,
        api_key: "re_secret_key",
        from: "red@example.com",
        public_url: "https://tejente.example.com",
        notify: self()
      )

  defp open(conn) do
    {:ok, view, _} = live(conn, "/setup")
    render_async(view, 30_000)
    view
  end

  defp recheck(view) do
    view |> element("#setup-recheck") |> render_click()
    render_async(view, 30_000)
  end

  test "ON39 one mail to the instance account, and no more while it goes well", ctx do
    view = open(ctx.conn)
    email = ctx.user.email

    assert_received {:mail, %{to: ^email, subject: subject}}
    assert subject =~ "prueba"
    assert has_element?(view, ~s(#check-mail[data-status="ok"]), email)
    assert has_element?(view, "#check-mail", "bandeja")

    recheck(view)
    other = open(ctx.conn)
    assert has_element?(other, ~s(#check-mail[data-status="ok"]), email)
    refute_received {:mail, _}
  end

  test "ON39 a failing mail warns with its commands and lets the person go on", ctx do
    use_mail(Refused)
    view = open(ctx.conn)

    assert_received {:mail, _}
    assert has_element?(view, ~s(#check-mail[data-status="warning"]), "no funciona")

    for command <- [
          "sudo tejente config set RESEND_API_KEY",
          "sudo tejente config set TEJENTE_MAIL_FROM",
          "sudo tejente restart"
        ] do
      assert has_element?(view, "#check-mail code", command)
    end

    refute render(view) =~ "re_secret_key"
    view |> element("#setup-continue") |> render_click()
    assert has_element?(view, "#setup-network")
  end

  test "ON6 ON39 with SMTP, a failing mail names the variables of SMTP", ctx do
    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: TejenteWeb.Mail.Smtp,
      host: "localhost",
      port: 1,
      tls: :starttls,
      from: "red@example.com",
      public_url: "https://tejente.example.com"
    )

    view = open(ctx.conn)
    assert has_element?(view, ~s(#check-mail[data-status="warning"]), "no funciona")

    for name <- ~w(TEJENTE_SMTP_HOST TEJENTE_SMTP_PORT TEJENTE_SMTP_USERNAME TEJENTE_SMTP_PASSWORD
                   TEJENTE_SMTP_TLS TEJENTE_MAIL_FROM) do
      assert has_element?(view, "#check-mail code", "sudo tejente config set " <> name)
    end

    refute has_element?(view, "#check-mail code", "RESEND_API_KEY")
  end

  test "ON39 after a failure, checking again sends another", ctx do
    use_mail(Refused)
    view = open(ctx.conn)
    assert_received {:mail, _}

    use_mail(TejenteWeb.Test.MailCapture)
    recheck(view)

    assert_received {:mail, _}
    assert has_element?(view, ~s(#check-mail[data-status="ok"]))
  end

  test "ON39 ON8 an adapter that raises warns and shows nothing of what it said", ctx do
    use_mail(Raising)
    view = open(ctx.conn)

    assert has_element?(view, ~s(#check-mail[data-status="warning"]))
    refute render(view) =~ "re_secret_key"
    refute render(view) =~ "provider said"
  end

  test "ON39 the mail is in the language of the page", ctx do
    conn =
      ctx.conn
      |> post("/language", %{"locale" => "en", "return_to" => "/setup"})
      |> recycle()

    open(conn)
    assert_received {:mail, %{subject: "Tejente: test mail"}}
  end
end
