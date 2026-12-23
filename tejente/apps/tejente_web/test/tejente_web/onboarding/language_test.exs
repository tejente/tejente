defmodule TejenteWeb.Onboarding.LanguageTest do
  # ON1, ON2: a visitor chooses the language; the choice is kept in the session and saved in the account.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.{ChangeLocale, FindLocale}

  setup do
    previous = Application.get_env(:tejente_web, :default_locale)
    Application.put_env(:tejente_web, :default_locale, "en")
    on_exit(fn -> Application.put_env(:tejente_web, :default_locale, previous) end)
    :ok
  end

  defp choose(conn, locale, return_to \\ "/log-in"),
    do: post(conn, "/language", %{"locale" => locale, "return_to" => return_to})

  defp stored(user) do
    {:ok, locale} = FindLocale.run(%{actor: user.actor})
    locale
  end

  test "ON1 the sign-in page offers English and Español and marks the one in use", %{conn: conn} do
    for path <- ["/log-in", "/"] do
      html = conn |> get(path) |> html_response(200)
      assert html =~ ~s(id="language-picker")
      assert html =~ ~r/aria-pressed="true"[^>]*value="en"|value="en"[^>]*aria-pressed="true"/
      assert html =~ "Español"
    end
  end

  test "ON1 a visitor's choice changes the sign-in page and stays", %{conn: conn} do
    conn = choose(conn, "es")
    assert redirected_to(conn) == "/log-in"
    assert get_session(conn, "locale_choice") == "es"

    conn = conn |> recycle() |> get("/log-in")
    assert html_response(conn, 200) =~ ~r/<html[^>]* lang="es"/
    assert html_response(conn, 200) =~ "Entrar"
  end

  test "ON1 an unsupported language changes nothing", %{conn: conn} do
    conn = choose(conn, "xx")
    assert redirected_to(conn) == "/log-in"
    refute get_session(conn, "locale_choice")
  end

  test "ON1 the return address is only a local path", %{conn: conn} do
    assert conn |> choose("es", "/setup?a=1") |> redirected_to() == "/setup?a=1"

    for bad <- [
          "https://evil.example",
          "//evil.example",
          "/\\evil.example",
          "/\t/evil.example",
          "javascript:alert(1)",
          "evil",
          "",
          nil
        ] do
      assert conn |> choose("es", bad) |> redirected_to() == "/"
    end
  end

  test "ON1 changing it is refused without the CSRF token", %{conn: conn} do
    assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
      conn
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
      |> post("/language", %{"locale" => "es"})
    end
  end

  test "ON2 the choice is saved in the account at sign-in with a password", %{conn: conn} do
    user = create_user()

    conn =
      conn
      |> choose("es")
      |> recycle()
      |> post("/log-in", %{"user" => %{"email" => user.email, "password" => user.password}})

    assert get_session(conn, "user_token")
    assert get_session(conn, "locale") == "es"
    assert stored(user) == "es"
  end

  test "ON2 the choice is saved in the account at sign-in with an e-mail code", %{conn: conn} do
    previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)

    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: TejenteWeb.Test.MailCapture,
      notify: self(),
      public_url: "http://localhost"
    )

    user = create_user()
    conn = conn |> choose("es") |> recycle()
    conn = post(conn, "/log-in/code", %{"user" => %{"email" => user.email}})
    [_, id] = Regex.run(~r/name="request_id" value="([0-9a-f-]{36})"/, html_response(conn, 200))
    assert_receive {:mail, message}, 2000
    [_, code] = Regex.run(~r/\b(\d{6})\b/, message.text)

    conn =
      conn
      |> recycle()
      |> post("/log-in/code/verify", %{
        "request_id" => id,
        "user" => %{"email" => user.email, "code" => code}
      })

    assert get_session(conn, "user_token")
    assert stored(user) == "es"
  end

  test "ON2 a language only taken from the browser is not saved", %{conn: conn} do
    user = create_user()

    conn
    |> put_req_header("accept-language", "es")
    |> get("/log-in")
    |> recycle()
    |> post("/log-in", %{"user" => %{"email" => user.email, "password" => user.password}})

    assert stored(user) == nil
  end

  test "ON2 without a choice the language of the account stands", %{conn: conn} do
    user = create_user()
    :ok = ChangeLocale.run(%{actor: user.actor, locale: "es"})

    conn
    |> put_req_header("accept-language", "en")
    |> post("/log-in", %{"user" => %{"email" => user.email, "password" => user.password}})

    assert stored(user) == "es"
  end

  test "ON2 the choice survives the step of a temporary password", %{conn: conn} do
    user = create_user()

    conn =
      conn
      |> Plug.Test.init_test_session(%{"locale" => "es", "locale_choice" => "es"})
      |> TejenteWeb.Auth.log_in_to_change("restricted", user.email)

    assert get_session(conn, "locale_choice") == "es"
  end

  test "ON2 a signed-in person changes it in the account", %{conn: conn} do
    {conn, user} = log_in(conn)

    conn = choose(conn, "es", "/settings")
    assert redirected_to(conn) == "/settings"
    assert stored(user) == "es"
  end
end
