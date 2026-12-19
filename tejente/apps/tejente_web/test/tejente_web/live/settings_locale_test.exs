defmodule TejenteWeb.SettingsLocaleTest do
  # I18N1, I18N3: the language selector of Ajustes.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.{FindActorBySessionToken, FindLocale, LogIn}

  setup %{conn: conn} do
    # the default language of production, not the one the tests of the older screens use
    previous = Application.get_env(:tejente_web, :default_locale)
    Application.put_env(:tejente_web, :default_locale, "en")
    on_exit(fn -> Application.put_env(:tejente_web, :default_locale, previous) end)
    {conn, user} = log_in(conn)
    %{conn: conn, user: user}
  end

  defp stored(user) do
    {:ok, locale} = FindLocale.run(%{actor: user.actor})
    locale
  end

  defp options(view),
    do:
      view
      |> element("#locale-select")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("option")
      |> Enum.map(fn o ->
        {hd(LazyHTML.attribute(o, "value")), o |> LazyHTML.text() |> String.trim()}
      end)

  test "I18N3 lists the supported languages by their own name", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/settings")
    assert options(view) == [{"en", "English"}, {"es", "Español"}]
    assert has_element?(view, ~s(#locale-select option[value="en"][selected]))
  end

  test "I18N1 choosing a language saves it, applies it and survives a new sign-in", %{
    conn: conn,
    user: user
  } do
    {:ok, view, _html} = live(conn, "/settings")
    assert stored(user) == nil

    {:ok, conn} =
      view |> form("#locale-form", %{locale: "es"}) |> render_change() |> follow_redirect(conn)

    assert stored(user) == "es"
    html = html_response(conn, 200)
    {:ok, view, _html} = live(conn)
    assert html =~ ~r/<html[^>]* lang="es"/
    assert has_element?(view, ~s(#locale-select option[value="es"][selected]))
    assert has_element?(view, "#language h2", "Idioma")
    assert render(view) =~ "Idioma guardado."

    # a new sign-in (a new session) in a browser that asks for English still opens in Spanish
    {:ok, token} = LogIn.run(%{email: user.email, password: user.password})
    {:ok, actor} = FindActorBySessionToken.run(%{token: token})
    assert {:ok, "es"} = FindLocale.run(%{actor: actor})

    fresh =
      build_conn()
      |> put_req_header("accept-language", "en")
      |> Plug.Test.init_test_session(%{"user_token" => token})

    html = fresh |> get("/networks") |> html_response(200)
    assert html =~ ~r/<html[^>]* lang="es"/
  end

  test "I18N1 a language the instance does not support is ignored", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, "/settings")
    render_hook(view, "change_locale", %{"locale" => "xx"})
    assert stored(user) == nil
    refute render(view) =~ "Language saved."
  end

  test "I18N3 a language added to the configuration appears with no code change", %{conn: conn} do
    previous = Application.get_env(:tejente_web, :locales)
    on_exit(fn -> Application.put_env(:tejente_web, :locales, previous) end)
    Application.put_env(:tejente_web, :locales, ["en", "es", "fr"])

    {:ok, view, _html} = live(conn, "/settings")
    assert {"fr", "Français"} in options(view)
  end
end
