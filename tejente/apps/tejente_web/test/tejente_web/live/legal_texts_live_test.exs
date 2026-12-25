defmodule TejenteWeb.LegalTextsLiveTest do
  # LT3-LT6, LT9: Settings > Legal texts of the instance.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.OpenRegistrationHelpers, only: [publish: 0, publish: 1]

  alias Tejente.Accounts.LegalTexts.Application.CurrentPublication
  alias Tejente.Accounts.Users.Application.RevokeRole
  alias TejenteWeb.Test.McpHelpers

  @path "/admin/settings/legal"

  defp current, do: elem(CurrentPublication.run(%{}), 1)

  defp owner do
    {conn, user} = log_in(build_conn(), ["instance_admin"])
    {:ok, view, html} = live(conn, @path)
    %{conn: conn, user: user, view: view, html: html}
  end

  defp submit(view, changes) do
    values =
      Map.merge(
        %{operator_name: "Estudio Nave", operator_contact: "legal@estudio.example"},
        changes
      )

    view |> form("#legal-form", legal: values) |> render_submit()
  end

  test "LT4 only the instance account gets there, by its tile" do
    {person, _} = log_in(build_conn())
    assert {:error, {:redirect, %{to: "/"}}} = live(person, @path)

    network = McpHelpers.unique("legal")
    McpHelpers.create_network(network, [])
    {admin, user} = log_in(build_conn())
    McpHelpers.add_member(network, user, "admin", [], true)
    assert {:error, {:redirect, %{to: "/"}}} = live(admin, @path)

    assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), @path)

    key = with_api_key(build_conn(), ["accounts.legal_texts.manage"], ["instance_admin"])
    assert {:error, {:redirect, %{to: "/log-in"}}} = live(key, @path)

    %{conn: conn} = owner()
    {:ok, grid, _} = live(conn, "/admin/settings")
    assert has_element?(grid, ~s(#tile-legal[href="#{@path}"]))
  end

  test "LT4 whoever loses the permission with the page open publishes nothing" do
    %{view: view, user: user} = owner()

    :ok =
      RevokeRole.run(%{
        user_id: user.id,
        role: "instance_admin",
        actor: Tejente.Shared.Actor.system()
      })

    assert submit(view, %{}) =~ "No tienes permiso"
    assert current() == nil
  end

  test "LT9 the fields start with the default; publishing says the number and changes the pages" do
    %{view: view, conn: conn, user: user, html: html} = owner()
    assert html =~ "This server runs Tejente"
    assert has_element?(view, ~s(#legal_based_on[value="0"]))

    assert submit(view, %{terms_en: "Terms of {{operator}}.", privacy_en: "Privacy."}) =~
             "Publicada la versión 1."

    assert current().published_by == user.id
    assert has_element?(view, ~s(#legal_based_on[value="1"]))
    public = build_conn() |> get("/legal/terms") |> html_response(200)
    assert public =~ "Terms of Estudio Nave."
    refute public =~ "texto por defecto"

    # what is in force fills the page of the next visit
    {:ok, again, _} = live(conn, @path)
    assert has_element?(again, "#legal_terms_en", "Terms of {{operator}}.")
    assert has_element?(again, ~s(#legal_operator_name[value="Estudio Nave"]))
  end

  test "LT3 what is missing or wrong is said at its field and nothing is published" do
    %{view: view} = owner()

    submit(view, %{operator_name: "", operator_contact: "nope", terms_en: " ", privacy_en: ""})
    assert has_element?(view, "#legal-error")
    assert has_element?(view, "#legal_operator_name-error", "Obligatorio")
    assert has_element?(view, "#legal_operator_contact-error", "https://")
    assert has_element?(view, "#legal_terms_en-error", "Obligatorio")
    assert has_element?(view, "#legal_privacy_en-error", "Obligatorio")

    submit(view, %{terms_en: "x", privacy_en: "x", privacy_es: String.duplicate("a", 50_001)})
    assert has_element?(view, "#legal_privacy_es-error", "50.000")
    refute has_element?(view, "#legal_terms_en-error")
    assert current() == nil
  end

  test "LT5 the second from the same number is told and keeps what it typed" do
    %{view: first} = owner()
    %{view: second} = owner()

    submit(first, %{terms_en: "First.", privacy_en: "First."})
    html = submit(second, %{terms_en: "Second, typed.", privacy_en: "Second."})

    assert html =~ "Otra persona publicó la versión 1"
    assert has_element?(second, "#legal_terms_en", "Second, typed.")
    assert has_element?(second, "#publication-1")
    assert current().number == 1
    assert current().terms_en == "First."

    # told, and knowing it, they may publish over it
    assert submit(second, %{terms_en: "Second, typed.", privacy_en: "Second."}) =~
             "Publicada la versión 2."
  end

  test "LT5 a page that reconnects keeps the number it started from" do
    %{view: view} = owner()
    publish()
    render_change(view, "change", %{"legal" => %{"based_on" => "0", "terms_en" => "Recovered."}})

    assert submit(view, %{terms_en: "Recovered.", privacy_en: "x"}) =~
             "Otra persona publicó la versión 1"

    assert current().terms_en != "Recovered."
  end

  test "LT6 the history shows every publication, with its texts, date and author" do
    %{view: view, user: user} = owner()

    for text <- ["Alpha.", "Beta.", "Gamma."],
        do: submit(view, %{terms_en: text, privacy_en: "P #{text}"})

    assert submit(view, %{terms_en: "Gamma.", privacy_en: "P Gamma."}) =~ "No ha cambiado nada"
    assert current().number == 3
    refute has_element?(view, "#publication-4")

    for {number, text} <- [{1, "Alpha."}, {2, "Beta."}, {3, "Gamma."}] do
      assert has_element?(view, "#publication-#{number}", user.email)
      assert has_element?(view, "#publication-#{number}", to_string(Date.utc_today().year))
      view |> element("#publication-#{number} button") |> render_click()
      assert has_element?(view, "#reading", text)
      assert has_element?(view, "#reading", "Estudio Nave")
    end
  end

  test "LT9 the preview renders what is typed, as the public pages, with the operator in place" do
    %{view: view} = owner()

    view
    |> form("#legal-form",
      legal: %{
        operator_name: "Estudio Nave",
        terms_en: "## Head\n\nBy {{operator}} <script>x</script>",
        terms_es: "Por {{operator}}."
      }
    )
    |> render_change()

    refute has_element?(view, "#preview")
    view |> element("#show-preview") |> render_click()
    assert has_element?(view, "#preview h2", "Head")
    assert has_element?(view, "#preview", "By Estudio Nave <script>x</script>")
    assert has_element?(view, "#preview", "Por Estudio Nave.")
    refute has_element?(view, "#preview script")
    assert current() == nil
  end

  test "LT9 putting the default back fills the English fields and empties the Spanish ones" do
    publish(%{
      terms_en: "Mine.",
      privacy_en: "Mine too.",
      terms_es: "Lo mío.",
      privacy_es: "Lo mío también."
    })

    %{view: view} = owner()
    view |> element("#use-default") |> render_click()
    assert has_element?(view, "#legal_terms_en", "This server runs Tejente")
    assert has_element?(view, "#legal_privacy_en", "Responsible for the data described here")
    refute render(view) =~ "Lo mío"
    assert has_element?(view, ~s(#legal_operator_name[value="Estudio Nave"]))
    assert has_element?(view, ~s(#legal_operator_contact[value="legal@estudio.example"]))
    assert current().number == 1
    assert current().terms_es == "Lo mío."
  end

  test "LT9 LT8 the page says that the contact alone is not the address of a link" do
    %{view: view} = owner()

    assert has_element?(
             view,
             "#legal-placeholders",
             "{{contact}} no sirve por sí solo como dirección de un enlace"
           )
  end
end
