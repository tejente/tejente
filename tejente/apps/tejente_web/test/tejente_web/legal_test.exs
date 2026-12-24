defmodule TejenteWeb.LegalTest do
  # AUTH17, OR2: the legal texts the instance provides.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.OpenRegistrationHelpers

  alias TejenteWeb.Legal

  test "OR2 they are published only when both have a text", %{conn: conn} do
    put_web(TejenteWeb.Legal, dir: nil)
    refute Legal.published?()
    assert conn |> get("/legal/terms") |> html_response(200) =~ "pendiente de publicar"

    legal(%{"terms.md" => "Uno", "privacy.md" => "  \n"})
    refute Legal.published?()
    assert conn |> get("/legal/privacy") |> html_response(200) =~ "pendiente de publicar"

    legal(%{"terms.md" => "Uno", "privacy.md" => "Dos"})
    assert Legal.published?()
    refute conn |> get("/legal/terms") |> html_response(200) =~ "pendiente de publicar"
  end

  test "OR2 AUTH17 headings, lists, bold and links are shown, and HTML is text", %{conn: conn} do
    legal(%{
      "privacy.md" => "x",
      "terms.md" => """
      # Uso

      Una frase
      en dos líneas con **peso** y [un enlace](https://example.com/a).

      - uno
      - dos

      <script>alert(1)</script> [malo](javascript:alert(1))
      """
    })

    html = conn |> get("/legal/terms") |> html_response(200) |> String.replace(" phx-r", "")
    assert html =~ ~r{<h2[^>]*>\s*Uso\s*</h2>}

    assert html =~
             "Una frase en dos líneas con <strong>peso</strong> y <a href=\"https://example.com/a\""

    assert html =~ "un enlace</a>."
    assert html =~ ~r{<li>\s*uno\s*</li>}
    assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
    refute html =~ ~s(href="javascript)
  end

  test "AUTH17 a text of one language goes before the common one", %{conn: conn} do
    legal(%{"terms.md" => "Common", "terms.es.md" => "Propio", "privacy.md" => "x"})
    assert conn |> get("/legal/terms") |> html_response(200) =~ "Propio"

    english = build_conn() |> put_req_header("accept-language", "en")
    assert english |> get("/legal/terms") |> html_response(200) =~ "Common"
  end
end
