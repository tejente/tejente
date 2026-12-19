defmodule TejenteWeb.I18nNewLanguageTest do
  # I18N acceptance: a new language is a folder of `priv/gettext/` and its code in the configuration, and
  # nothing in `lib/`. French is the proof: `priv/gettext/fr/` holds a small sample (login, settings, one
  # e-mail, two errors) and is NOT in the configuration of any environment: only this test adds `"fr"` to
  # the list. What is not translated falls back to the English of the code.
  use TejenteWeb.Test.ConnCase, async: false

  alias Mix.Tasks.Gettext.Check
  alias Tejente.Accounts.Users.Application.FindLocale
  alias TejenteWeb.Locale
  alias TejenteWeb.Mail.InvitationMail

  setup %{conn: conn} do
    previous = Application.get_env(:tejente_web, :locales)
    default = Application.get_env(:tejente_web, :default_locale)

    on_exit(fn ->
      Application.put_env(:tejente_web, :locales, previous)
      Application.put_env(:tejente_web, :default_locale, default)
    end)

    Application.put_env(:tejente_web, :default_locale, "en")
    {conn, user} = log_in(conn)
    %{conn: conn, user: user}
  end

  defp with_french, do: Application.put_env(:tejente_web, :locales, ["en", "es", "fr"])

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

  defp text(html), do: html |> LazyHTML.from_fragment() |> LazyHTML.text()

  test "the production configuration does not offer French", %{conn: conn} do
    assert Application.get_env(:tejente_web, :locales) == ["en", "es"]
    {:ok, view, _html} = live(conn, "/settings")
    assert options(view) == [{"en", "English"}, {"es", "Español"}]
  end

  test "with its code in the list, the selector offers Français and nothing changes in lib/", %{
    conn: conn
  } do
    with_french()
    {:ok, view, _html} = live(conn, "/settings")
    assert options(view) == [{"en", "English"}, {"es", "Español"}, {"fr", "Français"}]
  end

  test "choosing French shows the translated sample in French and the rest in English", %{
    conn: conn,
    user: user
  } do
    with_french()
    {:ok, view, _html} = live(conn, "/settings")

    {:ok, conn} =
      view |> form("#locale-form", %{locale: "fr"}) |> render_change() |> follow_redirect(conn)

    assert {:ok, "fr"} = FindLocale.run(%{actor: user.actor})

    html = html_response(conn, 200)
    assert html =~ ~r/<html[^>]* lang="fr"/
    {:ok, view, _html} = live(conn)
    page = render(view)

    # translated in the sample
    assert page =~ "Sessions ouvertes"
    assert page =~ "Langue de l&#39;application" or page =~ "Langue de l'application"
    assert has_element?(view, "#language h2", "Langue")
    assert page =~ "Langue enregistrée."

    # not translated: Gettext falls back to the English of the code, it does not break
    assert text(page) =~ "Change password"
    refute text(page) =~ "Changer le mot de passe"
  end

  test "the sign-in page follows the browser: French sample, English fallback", %{} do
    with_french()

    html =
      build_conn()
      |> put_req_header("accept-language", "fr-FR,fr;q=0.9,en;q=0.5")
      |> get("/log-in")
      |> html_response(200)

    assert html =~ ~r/<html[^>]* lang="fr"/
    assert html =~ "Se connecter"
    assert html =~ "Adresse e-mail"
    assert html =~ "Mot de passe"
    # not in the sample
    assert html =~ "The networks you belong to will appear after you sign in."
  end

  test "without its code in the list the folder does nothing: the browser gets English" do
    html =
      build_conn()
      |> put_req_header("accept-language", "fr")
      |> get("/log-in")
      |> html_response(200)

    assert html =~ ~r/<html[^>]* lang="en"/
    assert html =~ "Sign in"
    refute html =~ "Se connecter"
  end

  test "an e-mail in French: the sample is French, what is not in it stays English" do
    with_french()

    mail =
      InvitationMail.build(%{
        email: "luc@example.com",
        network_name: "estudio",
        actor_id: "luc",
        link: "https://example.com/i/abc",
        expires_at: ~U[2026-12-30 10:00:00Z],
        locale: "fr"
      })

    assert mail.subject == "Vous êtes invité à estudio"
    assert mail.html =~ "Rejoindre le réseau"
    # no French for this sentence yet
    assert mail.text =~ "If you were not expecting this invitation, ignore this message."
    refute mail.text =~ "invitation, ignorez"
  end

  test "an error of the sample in French" do
    with_french()
    assert Locale.supported_code("fr") == "fr"

    assert Gettext.with_locale(TejenteWeb.Gettext, "fr", fn ->
             Gettext.dgettext(TejenteWeb.Gettext, "errors", "Not found.")
           end) == "Introuvable."
  end

  test "mix gettext.check asks completeness only for the languages of the list" do
    partial = """
    msgid ""
    msgstr ""

    msgid "Hello"
    msgstr ""
    """

    files = %{"apps/web/priv/gettext/fr/LC_MESSAGES/default.po" => partial}

    # French is not in the list yet: not required. The day its code is added, the empty one is reported.
    assert [] = Check.untranslated(files, ["en", "es"])
    assert [problem] = Check.untranslated(files, ["en", "es", "fr"])
    assert problem =~ "Hello"
  end
end
