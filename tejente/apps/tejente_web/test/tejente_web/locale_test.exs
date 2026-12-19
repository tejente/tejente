defmodule TejenteWeb.LocaleTest do
  # I18N2, I18N3: the order of resolution of the language and its fall-back.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.ChangeLocale
  alias TejenteWeb.Locale

  # these tests are about the resolution itself, whose default is the one of production
  setup do
    previous = Application.get_env(:tejente_web, :default_locale)
    Application.put_env(:tejente_web, :default_locale, "en")
    on_exit(fn -> Application.put_env(:tejente_web, :default_locale, previous) end)
    :ok
  end

  defp resolved(conn, opts \\ []) do
    conn =
      conn
      |> Plug.Test.init_test_session(Keyword.get(opts, :session, %{}))
      |> maybe_header(opts[:accept])
      |> Plug.Conn.assign(:current_actor, opts[:actor] || Tejente.Shared.Actor.anonymous())
      |> Locale.call([])

    {conn.assigns.locale, Plug.Conn.get_session(conn, "locale"),
     Gettext.get_locale(TejenteWeb.Gettext)}
  end

  defp maybe_header(conn, nil), do: conn
  defp maybe_header(conn, value), do: Plug.Conn.put_req_header(conn, "accept-language", value)

  test "I18N2 without anything the default applies", %{conn: conn} do
    assert {"en", "en", "en"} = resolved(conn)
  end

  test "I18N2 the Accept-Language header decides on a first visit", %{conn: conn} do
    assert {"es", "es", "es"} = resolved(conn, accept: "es-ES,es;q=0.9,en;q=0.8")
    assert {"en", _, _} = resolved(conn, accept: "en-GB,en;q=0.9")
  end

  test "I18N2 the header is read by quality and unsupported languages are skipped", %{conn: conn} do
    assert {"es", _, _} = resolved(conn, accept: "fr;q=0.9, es;q=0.8, en;q=0.5")
    assert {"en", _, _} = resolved(conn, accept: "es;q=0.4, en;q=0.8")
    assert {"en", _, _} = resolved(conn, accept: "xx, yy;q=0.5, *;q=0.1")
    assert {"en", _, _} = resolved(conn, accept: "es;q=0, en;q=0.1")
    assert {"en", _, _} = resolved(conn, accept: ";;;,,,q=")
  end

  test "I18N2 the session wins over the header", %{conn: conn} do
    assert {"es", _, _} = resolved(conn, session: %{"locale" => "es"}, accept: "en")
  end

  test "I18N2 a language the instance does not support falls to the next, never fails", %{
    conn: conn
  } do
    assert {"es", "es", _} = resolved(conn, session: %{"locale" => "xx"}, accept: "es")
    assert {"en", "en", _} = resolved(conn, session: %{"locale" => "xx"}, accept: "yy")
    assert {"en", _, _} = resolved(conn, session: %{"locale" => 42})
  end

  test "I18N2 the language of the user wins over the session and the header", %{conn: conn} do
    user = create_user()
    :ok = ChangeLocale.run(%{actor: user.actor, locale: "es"})

    assert {"es", "es", "es"} =
             resolved(conn, actor: user.actor, session: %{"locale" => "en"}, accept: "en")
  end

  test "I18N2 a user whose stored language is no longer supported falls to the next", %{
    conn: conn
  } do
    user = create_user()
    :ok = ChangeLocale.run(%{actor: user.actor, locale: "xx"})
    assert {"es", _, _} = resolved(conn, actor: user.actor, accept: "es")
    assert {"en", _, _} = resolved(conn, actor: user.actor)
  end

  test "I18N3 the supported list and the default are configuration" do
    previous = Application.get_env(:tejente_web, :locales)
    previous_default = Application.get_env(:tejente_web, :default_locale)

    on_exit(fn ->
      Application.put_env(:tejente_web, :locales, previous)
      Application.put_env(:tejente_web, :default_locale, previous_default)
    end)

    Application.put_env(:tejente_web, :locales, ["en", "es", "fr"])
    assert Locale.supported_code("fr-CA") == "fr"
    assert Locale.resolve(nil, nil, "fr") == "fr"
    assert Locale.options() == [{"en", "English"}, {"es", "Español"}, {"fr", "Français"}]

    Application.put_env(:tejente_web, :locales, ["es", "en"])
    Application.put_env(:tejente_web, :default_locale, "es")
    assert Locale.resolve(nil, nil, nil) == "es"

    # a default that is not on the list never breaks it
    Application.put_env(:tejente_web, :default_locale, "zz")
    assert Locale.default() == "es"
  end

  test "I18N2 a language without a known name is shown by its code" do
    previous = Application.get_env(:tejente_web, :locales)
    on_exit(fn -> Application.put_env(:tejente_web, :locales, previous) end)
    Application.put_env(:tejente_web, :locales, ["en", "nl"])
    assert {"nl", "nl"} in Locale.options()
  end

  describe "pages" do
    test "I18N2 a new visitor with Accept-Language en or es sees the matching html lang", %{
      conn: conn
    } do
      en = conn |> put_req_header("accept-language", "en") |> get("/log-in") |> html_response(200)
      assert en =~ ~r/<html[^>]* lang="en"/

      es =
        build_conn()
        |> put_req_header("accept-language", "es")
        |> get("/log-in")
        |> html_response(200)

      assert es =~ ~r/<html[^>]* lang="es"/
    end

    test "I18N2 an unsupported header gives the default html lang", %{conn: conn} do
      html =
        conn |> put_req_header("accept-language", "xx") |> get("/log-in") |> html_response(200)

      assert html =~ ~r/<html[^>]* lang="en"/
    end

    test "I18N2 a LiveView mounts in the language of the user", %{conn: conn} do
      {conn, user} = log_in(conn)
      :ok = ChangeLocale.run(%{actor: user.actor, locale: "es"})

      {:ok, view, html} = live(conn, "/settings")
      assert html =~ ~r/<html[^>]* lang="es"/
      assert has_element?(view, ~s(#locale-select option[value="es"][selected]))
      assert Gettext.get_locale(TejenteWeb.Gettext) == "es"
    end
  end
end
