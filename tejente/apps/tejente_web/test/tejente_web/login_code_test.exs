defmodule TejenteWeb.LoginCodeTest do
  # CL1..CL7 (redesign F1c): sign in with a six-digit code sent by e-mail.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Accounts.Shared.Infrastructure.Repo
  alias Tejente.Accounts.Users.Application.CreateTemporaryUser
  alias Tejente.Shared.Actor

  @sent "Te hemos enviado un código. Caduca en 10 minutos."
  @new "my own long passphrase"

  defmodule AsyncCapture do
    @moduledoc "A mail adapter that sends to the test, from wherever it runs, after an optional delay."
    @behaviour TejenteWeb.Mail

    @impl true
    def deliver(message, config) do
      if delay = config[:delay], do: Process.sleep(delay)
      send(config[:notify], {:mail, message})
      :ok
    end
  end

  defp mail_on(extra \\ []) do
    previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

    Application.put_env(
      :tejente_web,
      TejenteWeb.Mail,
      [adapter: AsyncCapture, public_url: "http://localhost", notify: self()] ++ extra
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)
  end

  defp ask(email, ip \\ nil) do
    conn = if ip, do: put_req_header(build_conn(), "x-forwarded-for", ip), else: build_conn()
    post(conn, ~p"/log-in/code", %{user: %{email: email}})
  end

  defp request_id(conn) do
    [_, id] = Regex.run(~r/name="request_id" value="([0-9a-f-]{36})"/, html_response(conn, 200))
    id
  end

  defp code_from(message) do
    [_, code] = Regex.run(~r/\b(\d{6})\b/, message.text)
    code
  end

  defp verify(email, id, code, ip \\ nil) do
    conn = if ip, do: put_req_header(build_conn(), "x-forwarded-for", ip), else: build_conn()
    post(conn, ~p"/log-in/code/verify", %{request_id: id, user: %{email: email, code: code}})
  end

  # asks and reads the code from the mail
  defp issue(email) do
    conn = ask(email)
    assert_receive {:mail, message}, 2000
    {request_id(conn), code_from(message)}
  end

  defp wrong(code), do: if(code == "000000", do: "000001", else: "000000")

  # the pages are the same but for the CSRF token and the id of each request
  defp body(conn, status),
    do:
      conn
      |> html_response(status)
      |> String.replace(~r/content="[\w-]{40,}"/, "content=\"csrf\"")
      |> String.replace(~r/name="request_id" value="[^"]*"/, "name=\"request_id\" value=\"id\"")
      |> String.replace(~r/<strong>[^<]*@[^<]*<\/strong>/, "<strong>email</strong>")
      |> String.replace(
        ~r/name="_csrf_token" value="[^"]*"/,
        "name=\"_csrf_token\" value=\"csrf\""
      )
      |> String.replace(~r/value="[^"@]+@[^"]+"/, "value=\"email\"")

  defp temporary_user do
    email = "temp-#{System.unique_integer([:positive])}@example.com"

    {:ok, %{temporary_password: password}} =
      CreateTemporaryUser.run(%{
        actor: Actor.user(Ecto.UUID.generate(), ["accounts.user.create_temporary"]),
        id: Ecto.UUID.generate(),
        email: email
      })

    %{email: email, password: password}
  end

  describe "without mail configured" do
    test "CL1 every route of the code is a 404 and the sign-in page has no button" do
      assert build_conn() |> get(~p"/log-in/code") |> html_response(404)

      assert build_conn()
             |> post(~p"/log-in/code", %{user: %{email: "a@b.es"}})
             |> html_response(404)

      assert build_conn()
             |> post(~p"/log-in/code/verify", %{request_id: Ecto.UUID.generate(), user: %{}})
             |> html_response(404)

      html = build_conn() |> get(~p"/log-in") |> html_response(200)
      refute html =~ "Enviarme un código"
      refute html =~ "/log-in/code"
    end
  end

  describe "with mail configured" do
    setup do
      mail_on()
      :ok
    end

    test "CL1 the sign-in page offers the code and the page asks for the e-mail" do
      html = build_conn() |> get(~p"/log-in") |> html_response(200)
      assert html =~ "Enviarme un código"
      assert html =~ ~s(href="/log-in/code")

      page = build_conn() |> get(~p"/log-in/code") |> html_response(200)
      assert page =~ "Enviarme un código"
      assert page =~ ~s(name="user[email]")
    end

    test "CL1 asking shows the page to type the six digits with 'Enviar otro código'" do
      user = create_user()
      conn = ask(user.email)
      html = html_response(conn, 200)

      assert html =~ @sent
      assert html =~ "Código de 6 cifras"
      assert html =~ ~s(name="user[code]")
      assert html =~ ~s(autocomplete="one-time-code")
      assert html =~ ~s(inputmode="numeric")
      assert html =~ "Enviar otro código"
      assert html =~ ~s(value="#{user.email}")
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "CL2 an e-mail with account and one without get the same status and the same page" do
      user = create_user()

      with_account = ask(user.email)
      without = ask("nobody-#{System.unique_integer([:positive])}@example.com")

      assert html_response(with_account, 200) =~ @sent
      assert with_account.status == without.status

      assert body(with_account, 200) == body(without, 200)
    end

    test "CL2 mail goes only to the e-mail with an account, and the code is nowhere else" do
      user = create_user()

      log =
        capture_log([level: :debug], fn ->
          ask("nobody@example.com")
          refute_receive {:mail, _}, 200
          ask(user.email)
          assert_receive {:mail, message}, 2000
          send(self(), {:got, message})
        end)

      assert_received {:got, message}
      assert message.to == user.email
      assert message.subject =~ "código"
      code = code_from(message)
      assert message.html =~ code
      refute log =~ code

      # nothing readable in the database either: only a salted hash, and no event carries it
      rows = Repo.query!("SELECT salt, code_hash, email FROM accounts.login_codes").rows
      refute inspect(rows) =~ code

      refute Repo.query!("SELECT payload::text FROM accounts.domain_events").rows |> inspect() =~
               code
    end

    test "CL2 the mail is sent outside the request: the answer takes the same time with and without account" do
      mail_on(delay: 800)
      user = create_user()

      {with_account, answer} = :timer.tc(fn -> ask(user.email) end, :millisecond)
      assert html_response(answer, 200)
      refute_received {:mail, _}

      {without, _} =
        :timer.tc(
          fn -> ask("ghost-#{System.unique_integer([:positive])}@example.com") end,
          :millisecond
        )

      # a synchronous send would add the whole delay to the account's answer
      assert with_account < 400
      assert abs(with_account - without) < 400

      assert_receive {:mail, _}, 3000
    end

    test "CL2 the fourth request for an e-mail and the eleventh from an IP send nothing, same answer" do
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

    test "CL5 the right code enters, registers the browser and the code works once" do
      user = create_user()
      {id, code} = issue(user.email)

      conn =
        build_conn()
        |> put_req_header("user-agent", "Mozilla/5.0 (Macintosh) Safari/605.1.15")
        |> post(~p"/log-in/code/verify", %{request_id: id, user: %{email: user.email, code: code}})

      assert redirected_to(conn) == ~p"/networks"
      session = get_session(conn, "user_token")
      assert session

      assert {:ok, [%{user_agent: "Mozilla/5.0 (Macintosh) Safari/605.1.15", current: true}]} =
               Tejente.Accounts.Users.Application.ListSessions.run(%{
                 actor: Actor.user(user.id, []),
                 session_token: session
               })
               |> then(fn {:ok, list} -> {:ok, Enum.filter(list, & &1.current)} end)

      assert html_response(verify(user.email, id, code), 401) =~ "no es válido"

      assert %{rows: [[1]]} =
               Repo.query!(
                 "SELECT count(*) FROM accounts.domain_events WHERE name = 'accounts.user.code_login.v1'"
               )
    end

    test "CL4 a wrong code shows the same message as an expired, used or invented one, and keeps the request" do
      user = create_user()
      {id, code} = issue(user.email)

      wrong = verify(user.email, id, wrong(code))
      assert html_response(wrong, 401) =~ "El código no es válido"
      assert html_response(wrong, 401) =~ ~s(name="request_id" value="#{id}")

      invented = verify(user.email, Ecto.UUID.generate(), "123456")
      assert body(invented, 401) == body(wrong, 401)

      Repo.query!("UPDATE accounts.login_codes SET expires_at = now() - interval '1 minute'")
      expired = verify(user.email, id, code)
      assert body(expired, 401) == body(wrong, 401)

      assert body(verify(user.email, "nope", code), 401) == body(wrong, 401)
      assert body(verify(user.email, id, nil), 401) == body(wrong, 401)
    end

    test "CL4 five wrong tries burn the code: the sixth with the right one fails and a new one is asked" do
      user = create_user()
      {id, code} = issue(user.email)

      for _ <- 1..5, do: assert(html_response(verify(user.email, id, wrong(code)), 401))
      assert html_response(verify(user.email, id, code), 401) =~ "El código no es válido"

      {id2, code2} = issue(user.email)
      assert redirected_to(verify(user.email, id2, code2)) == ~p"/networks"
    end

    test "CL3 the code is in no log, neither when asked nor when typed right or wrong" do
      user = create_user()

      log =
        capture_log([level: :debug], fn ->
          {id, code} = issue(user.email)
          verify(user.email, id, wrong(code))
          verify(user.email, id, code)
          send(self(), {:code, code})
        end)

      assert_received {:code, code}
      refute log =~ code
    end

    test "CL6 an account with a temporary password lands on the page to choose one, and the temporary one stops working" do
      user = temporary_user()
      {id, code} = issue(user.email)

      conn = verify(user.email, id, code)
      assert redirected_to(conn) == ~p"/change-password"
      refute get_session(conn, "user_token")
      assert get_session(conn, "change_token")

      changed =
        conn
        |> recycle()
        |> post(~p"/change-password", %{
          user: %{password: @new, password_confirmation: @new}
        })

      assert redirected_to(changed) == ~p"/networks"

      old =
        post(build_conn(), ~p"/log-in", %{user: %{email: user.email, password: user.password}})

      assert html_response(old, 401)

      fresh = post(build_conn(), ~p"/log-in", %{user: %{email: user.email, password: @new}})
      assert redirected_to(fresh) == ~p"/networks"
    end

    test "CL7 eight wrong codes close the door with a wait, right code included, as a wrong password would" do
      user = create_user()
      {id, code} = issue(user.email)
      for _ <- 1..5, do: verify(user.email, id, wrong(code))
      {id2, code2} = issue(user.email)
      for _ <- 1..3, do: verify(user.email, id2, wrong(code2))

      {id3, code3} = issue(user.email)
      blocked = verify(user.email, id3, code3)
      assert html_response(blocked, 429) =~ "Demasiados intentos"

      password =
        post(build_conn(), ~p"/log-in", %{user: %{email: user.email, password: user.password}})

      assert html_response(password, 429) =~ "Demasiados intentos"
    end
  end
end
