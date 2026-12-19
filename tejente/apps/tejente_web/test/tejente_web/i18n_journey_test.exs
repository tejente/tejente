defmodule TejenteWeb.I18nJourneyTest do
  # I18N acceptance, end to end: a person whose browser asks for English signs in and sees English, chooses
  # Spanish in their profile, signs out, comes back from another browser that still asks for English and
  # finds Spanish: the language belongs to the person, not to the browser.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.FindLocale

  setup do
    previous = Application.get_env(:tejente_web, :default_locale)
    on_exit(fn -> Application.put_env(:tejente_web, :default_locale, previous) end)
    Application.put_env(:tejente_web, :default_locale, "en")
    %{user: create_user()}
  end

  defp browser, do: build_conn() |> put_req_header("accept-language", "en")

  defp sign_in(conn, user) do
    conn = post(conn, ~p"/log-in", %{user: %{email: user.email, password: user.password}})
    assert redirected_to(conn) =~ "/"
    # the next request of the same browser: its cookie, and the header it always sends
    conn |> recycle() |> put_req_header("accept-language", "en")
  end

  defp lang(html), do: Regex.run(~r/<html[^>]* lang="(\w+)"/, html) |> List.last()

  test "English browser, Spanish chosen in the profile, still Spanish on the next sign-in", %{
    user: user
  } do
    # 1. the sign-in page, before anyone is known: the browser asks for English
    login = browser() |> get(~p"/log-in") |> html_response(200)
    assert lang(login) == "en"
    assert login =~ "Sign in"

    # 2. signed in, the UI is English
    conn = sign_in(browser(), user)
    {:ok, view, html} = live(conn, "/settings")
    assert lang(html) == "en"
    assert html =~ "Open sessions"
    assert has_element?(view, "#language h2", "Language")
    assert {:ok, nil} = FindLocale.run(%{actor: user.actor})

    # 3. the person chooses Spanish in their profile
    {:ok, conn} =
      view |> form("#locale-form", %{locale: "es"}) |> render_change() |> follow_redirect(conn)

    assert {:ok, "es"} = FindLocale.run(%{actor: user.actor})
    {:ok, view, html} = live(conn)
    assert lang(html) == "es"
    assert has_element?(view, "#language h2", "Idioma")
    assert render(view) =~ "Sesiones abiertas"

    # 4. signs out; the sign-in page of a browser that asks for English is English again
    conn = delete(conn, ~p"/log-out")
    assert redirected_to(conn)
    anonymous = get(browser(), ~p"/log-in") |> html_response(200)
    assert lang(anonymous) == "en"

    # 5. another browser, still asking for English, signs in: Spanish, because the language is the person's
    conn = sign_in(browser(), user)
    page = conn |> get("/settings") |> html_response(200)
    assert lang(page) == "es"
    assert page =~ "Sesiones abiertas"
    refute page =~ "Open sessions"
    assert {:ok, "es"} = FindLocale.run(%{actor: user.actor})
  end
end
