defmodule TejenteWeb.AccountSettingsTest do
  # AUTH13, AUTH16 (redesign F1, mock-up Ajustes): the password and the sessions of the account.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.{FindActorBySessionToken, LogIn}
  alias TejenteWeb.Mail
  alias TejenteWeb.Test.McpHelpers

  @new "a brand new passphrase"
  @safari "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.0 Safari/605.1.15"
  @phone "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile/15E148 Safari/604.1"

  setup %{conn: conn} do
    {conn, user} = log_in(conn)
    previous = Application.get_env(:tejente_web, Mail)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, Mail, previous),
        else: Application.delete_env(:tejente_web, Mail)
    end)

    %{conn: conn, user: user}
  end

  defp change(view, current, new, repeat \\ nil, close_others \\ "true") do
    view
    |> form("#password-form",
      pw: %{current: current, new: new, repeat: repeat || new, close_others: close_others}
    )
    |> render_submit()
  end

  test "NX21 without the script the password form posts, and echoes and logs nothing", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/settings")
    assert has_element?(view, "form#password-form[method=post]")

    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      ExUnit.CaptureLog.capture_log([level: :debug], fn ->
        posted =
          post(conn, "/settings?net=estudio", %{
            "pw" => %{
              "current" => "nutria-current",
              "new" => "nutria-new",
              "repeat" => "nutria-new"
            }
          })

        assert redirected_to(posted, 303) == "/settings?net=estudio"
        refute posted.resp_body =~ "nutria"
      end)

    refute log =~ "nutria"
  end

  test "AUTH13 shows the e-mail and, in a network, the name its admin gave, read-only", %{
    conn: conn,
    user: user
  } do
    McpHelpers.create_network("estudio", [])
    McpHelpers.add_member("estudio", user, "laura-gil", [])

    {:ok, view, html} = live(conn, "/settings?net=estudio")

    assert html =~ user.email
    assert has_element?(view, "#profile", "laura-gil")
    refute has_element?(view, ~s(#profile input[name*="name"]))
    refute html =~ "Guardar"
  end

  test "AUTH13 changes the password with the current one and keeps this session", %{
    conn: conn,
    user: user
  } do
    {:ok, view, _} = live(conn, "/settings")

    html = change(view, user.password, @new)
    assert html =~ "Contraseña cambiada"

    assert {:error, :invalid_credentials} =
             LogIn.run(%{email: user.email, password: user.password})

    assert {:ok, _} = LogIn.run(%{email: user.email, password: @new})
    assert {:ok, _} = FindActorBySessionToken.run(%{token: user.token})
  end

  test "AUTH13 it closes the other sessions unless asked not to", %{conn: conn, user: user} do
    {:ok, other} = LogIn.run(%{email: user.email, password: user.password})
    {:ok, view, _} = live(conn, "/settings")

    change(view, user.password, @new)
    assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: other})

    {:ok, again} = LogIn.run(%{email: user.email, password: @new})
    change(view, @new, "yet another passphrase", nil, "false")
    assert {:ok, _} = FindActorBySessionToken.run(%{token: again})
  end

  test "AUTH13 a wrong current password, a short one or one that does not match changes nothing",
       %{
         conn: conn,
         user: user
       } do
    {:ok, view, _} = live(conn, "/settings")

    assert change(view, "wrong password!!", @new) =~ "contraseña actual no es correcta"
    assert change(view, user.password, "short") =~ "12 y 72"
    assert change(view, user.password, @new, "nothing alike") =~ "no coinciden"

    assert {:ok, _} = LogIn.run(%{email: user.email, password: user.password})
  end

  test "AUTH13 says a notice was sent only when mail is configured", %{conn: conn, user: user} do
    {:ok, view, _} = live(conn, "/settings")
    refute change(view, user.password, @new) =~ "aviso al correo"

    test = self()

    Application.put_env(:tejente_web, Mail,
      adapter: Mail.Resend,
      api_key: "re_k",
      from: "Red <red@estudio.es>",
      public_url: "https://red.estudio.es",
      post: fn _url, _headers, body ->
        send(test, {:mail, JSON.decode!(body)})
        {:ok, 200, "{}"}
      end
    )

    html = change(view, @new, "and a third passphrase!!")
    assert html =~ "aviso al correo"
    assert_received {:mail, %{"to" => [to], "subject" => subject, "text" => text}}
    assert to == user.email
    assert subject =~ "contraseña"
    refute text =~ "and a third passphrase!!"
  end

  describe "sessions (AUTH16)" do
    setup %{user: user} do
      {:ok, laptop} =
        LogIn.run(%{email: user.email, password: user.password, user_agent: @safari})

      {:ok, phone} = LogIn.run(%{email: user.email, password: user.password, user_agent: @phone})
      %{laptop: laptop, phone: phone}
    end

    test "they are listed with their browser, this one marked", %{conn: conn} do
      {:ok, view, _} = live(conn, "/settings")

      assert has_element?(view, "#sessions", "Safari en macOS")
      assert has_element?(view, "#sessions", "Safari en iOS")
      assert has_element?(view, "#sessions [data-current]", "Esta sesión")
      assert has_element?(view, "#sessions [data-session]", "Navegador sin identificar")
    end

    test "one can be closed, and not this one", %{conn: conn, laptop: laptop} do
      {:ok, view, _} = live(conn, "/settings")

      id =
        Regex.run(
          ~r/data-session="([^"]+)"[^>]*>\s*(?:(?!data-session).)*Safari en macOS/s,
          render(view),
          capture: :all_but_first
        )
        |> hd()

      view |> element("#revoke-#{id}") |> render_click()

      assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: laptop})
      refute has_element?(view, "#sessions", "Safari en macOS")
      refute has_element?(view, "#sessions [data-current] button")
    end

    test "all the others can be closed at once", %{
      conn: conn,
      user: user,
      laptop: laptop,
      phone: phone
    } do
      {:ok, view, _} = live(conn, "/settings")

      view |> element("#revoke-others") |> render_click()

      for token <- [laptop, phone],
          do: assert({:error, :invalid_token} = FindActorBySessionToken.run(%{token: token}))

      assert {:ok, _} = FindActorBySessionToken.run(%{token: user.token})
      assert has_element?(view, "#sessions [data-current]")
      refute has_element?(view, "#revoke-others")
    end
  end
end
