defmodule TejenteWeb.PasswordRecoveryTest do
  # PWR1..PWR7 (redesign F1b): forgot the password, get a link by e-mail, choose another.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias TejenteWeb.Test.MailCapture

  @new "my own long passphrase"
  @sent "Si el correo tiene cuenta, el enlace ya va de camino."

  defp mail_on do
    previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: MailCapture,
      notify: self(),
      public_url: "http://localhost"
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)
  end

  defp ask(email, ip \\ nil) do
    conn = if ip, do: put_req_header(build_conn(), "x-forwarded-for", ip), else: build_conn()
    post(conn, ~p"/password/recover", %{user: %{email: email}})
  end

  defp token_from(message) do
    [_, token] = Regex.run(~r{/password/reset\?token=([A-Za-z0-9_-]+)}, message.text)
    token
  end

  # the pages are the same but for the CSRF token of each request
  defp body(conn, status),
    do:
      conn
      |> html_response(status)
      |> String.replace(~r/content="[\w-]{40,}"/, "content=\"csrf\"")

  defp reset(token, password \\ @new, repeat \\ nil) do
    post(build_conn(), ~p"/password/reset", %{
      token: token,
      user: %{password: password, password_confirmation: repeat || password}
    })
  end

  describe "without mail configured" do
    test "PWR1 every route of the recovery is a 404 and the sign-in page says to ask the admin" do
      assert build_conn() |> get(~p"/password/recover") |> html_response(404)

      assert build_conn()
             |> post(~p"/password/recover", %{user: %{email: "a@b.es"}})
             |> html_response(404)

      assert build_conn() |> get(~p"/password/reset?token=abc") |> html_response(404)
      assert build_conn() |> post(~p"/password/reset", %{token: "abc"}) |> html_response(404)

      html = build_conn() |> get(~p"/log-in") |> html_response(200)
      assert html =~ "Pide a quien administra la red que te la restablezca"
      refute html =~ "/password/recover"
    end
  end

  describe "with mail configured" do
    setup do
      mail_on()
      :ok
    end

    test "PWR1 the sign-in page offers the link to ask" do
      html = build_conn() |> get(~p"/log-in") |> html_response(200)
      assert html =~ ~s(href="/password/recover")
      assert html =~ "¿La has olvidado?"
      refute html =~ "Pide a quien administra la red que te la restablezca"

      page = build_conn() |> get(~p"/password/recover") |> html_response(200)
      assert page =~ "Nueva contraseña"
      assert page =~ "Caduca en una hora"
      assert page =~ ~s(name="user[email]")
    end

    test "PWR2 an e-mail with account and one without get the same status and the same page" do
      user = create_user()

      with_account = ask(user.email)
      without = ask("nobody-#{System.unique_integer([:positive])}@example.com")

      assert html_response(with_account, 200) =~ @sent
      assert with_account.status == without.status
      assert body(with_account, 200) == body(without, 200)
    end

    test "PWR2 mail goes only to the e-mail with an account, with the link and no token elsewhere" do
      user = create_user()

      log =
        capture_log([level: :debug], fn ->
          ask("nobody@example.com")
          refute_receive {:mail, _}, 200
          ask(user.email)
        end)

      assert_receive {:mail, message}, 2000
      assert message.to == user.email
      assert message.text =~ "http://localhost/password/reset?token="
      assert message.html =~ "/password/reset?token="
      assert message.subject =~ "contraseña"

      token = token_from(message)
      refute log =~ token

      # nothing readable in the database either: only the hash is there
      alias Tejente.Accounts.Shared.Infrastructure.Repo
      rows = Repo.query!("SELECT token_hash FROM accounts.session_tokens").rows
      refute Enum.any?(rows, fn [hash] -> Base.url_encode64(hash, padding: false) == token end)

      refute Repo.query!("SELECT payload::text FROM accounts.domain_events").rows |> inspect() =~
               token
    end

    test "PWR2 the answer does not wait for the mail: it leaves the request" do
      user = create_user()

      Application.put_env(:tejente_web, TejenteWeb.Mail,
        adapter: MailCapture,
        notify: self(),
        delay: 400,
        public_url: "http://localhost"
      )

      assert html_response(ask(user.email), 200) =~ @sent
      refute_received {:mail, _}
      assert_receive {:mail, _}, 2000
    end

    test "PWR3 the fourth request for an e-mail and the eleventh from an IP send nothing, same answer" do
      user = create_user()

      for n <- 1..3 do
        ask(user.email, "198.51.100.#{n}")
        assert_receive {:mail, _}, 2000
      end

      fourth = ask(user.email, "198.51.100.9")
      refute_receive {:mail, _}, 200
      assert html_response(fourth, 200) =~ @sent

      others = for _ <- 1..11, do: create_user()
      {ten, [eleventh]} = Enum.split(others, 10)

      for u <- ten do
        ask(u.email, "192.0.2.50")
        assert_receive {:mail, _}, 2000
      end

      response = ask(eleventh.email, "192.0.2.50")
      refute_receive {:mail, _}, 200
      assert html_response(response, 200) =~ @sent
    end

    test "PWR4 the link opens the page to choose a password, with no referrer and no cache" do
      user = create_user()
      ask(user.email)
      assert_receive {:mail, message}, 2000
      token = token_from(message)

      conn = get(build_conn(), ~p"/password/reset?token=#{token}")
      html = html_response(conn, 200)

      assert html =~ "Elige tu contraseña"
      assert html =~ ~s(autocomplete="new-password")
      assert html =~ "Entre 12 y 72 caracteres"
      assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "PWR5 choosing a password closes every session, enters with a new one and spends the link" do
      user = create_user()
      ask(user.email)
      assert_receive {:mail, message}, 2000
      token = token_from(message)

      conn = reset(token)
      assert redirected_to(conn) == ~p"/networks"
      new_session = get_session(conn, "user_token")
      assert new_session && new_session != user.token

      assert {:ok, _} =
               Tejente.Accounts.Users.Application.FindActorBySessionToken.run(%{
                 token: new_session
               })

      assert {:error, :invalid_token} =
               Tejente.Accounts.Users.Application.FindActorBySessionToken.run(%{
                 token: user.token
               })

      old =
        post(build_conn(), ~p"/log-in", %{user: %{email: user.email, password: user.password}})

      assert html_response(old, 401)

      fresh = post(build_conn(), ~p"/log-in", %{user: %{email: user.email, password: @new}})
      assert redirected_to(fresh) == ~p"/networks"

      again = reset(token, "another long passphrase")
      assert html_response(again, 410) =~ "Este enlace ya no sirve"
    end

    test "PWR4 an invented, used and expired link show the same message" do
      user = create_user()
      ask(user.email)
      assert_receive {:mail, message}, 2000
      token = token_from(message)

      invented = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
      page = get(build_conn(), ~p"/password/reset?token=#{invented}")
      assert html_response(page, 410) =~ "Este enlace ya no sirve"

      assert redirected_to(reset(token)) == ~p"/networks"
      used = get(build_conn(), ~p"/password/reset?token=#{token}")
      assert body(used, 410) == body(page, 410)

      assert body(get(build_conn(), ~p"/password/reset"), 410) == body(page, 410)

      # expired: the stored token is older than an hour
      ask(user.email)
      assert_receive {:mail, second}, 2000
      second_token = token_from(second)

      Tejente.Accounts.Shared.Infrastructure.Repo.query!(
        "UPDATE accounts.session_tokens SET inserted_at = now() - interval '61 minutes' WHERE context = 'password_recovery'"
      )

      expired = get(build_conn(), ~p"/password/reset?token=#{second_token}")
      assert body(expired, 410) == body(page, 410)
      assert body(reset(second_token), 410) == body(page, 410)
    end

    test "PWR4 a bad password is refused with the reason and the link stays good" do
      user = create_user()
      ask(user.email)
      assert_receive {:mail, message}, 2000
      token = token_from(message)

      assert html_response(reset(token, "short"), 422) =~ "entre 12 y 72"
      assert html_response(reset(token, @new, "different one"), 422) =~ "no coinciden"
      assert redirected_to(reset(token)) == ~p"/networks"
    end

    test "PWR6 recovering does not clear the wrong passwords of AUTH18" do
      user = create_user()

      for _ <- 1..8,
          do:
            Tejente.Accounts.Users.Infrastructure.LoginThrottle.record_failure(
              String.downcase(user.email),
              DateTime.utc_now()
            )

      ask(user.email)
      assert_receive {:mail, message}, 2000
      assert redirected_to(reset(token_from(message))) == ~p"/networks"

      blocked = post(build_conn(), ~p"/log-in", %{user: %{email: user.email, password: @new}})
      assert html_response(blocked, 429) =~ "Demasiados intentos"
    end
  end
end
