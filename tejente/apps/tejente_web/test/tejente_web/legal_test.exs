defmodule TejenteWeb.LegalTest do
  # AUTH17, OR2, LT1, LT7, LT8, LT10: the public pages of the legal texts.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.OpenRegistrationHelpers

  alias TejenteWeb.Legal

  @notice "Este es el texto por defecto de Tejente"

  defp page(conn \\ build_conn(), document),
    do: conn |> get("/legal/#{document}") |> html_response(200) |> String.replace(" phx-r", "")

  defp english, do: put_req_header(build_conn(), "accept-language", "en")

  test "LT1 a new instance shows the default texts and says they are not published" do
    refute Legal.published?()

    terms = page("terms")
    assert terms =~ @notice
    assert terms =~ "This server runs Tejente, a company brain"
    assert terms =~ "It is run by the operator of this server (the &quot;operator&quot;)"
    assert terms =~ "write to the operator at a contact not published yet."
    refute terms =~ "{{"

    privacy = page(english(), "privacy")
    assert privacy =~ "This is the default text of Tejente"
    assert privacy =~ ~r{<h2[^>]*>\s*7\. Cookies\s*</h2>}

    assert privacy =~
             "Responsible for the data described here: the operator of this server. Contact: a contact not published yet."

    assert privacy =~ "The administrators of a network can export all of it as a file."
    refute privacy =~ "There is no export"

    refute privacy =~ "{{"
  end

  test "OR16 the default terms cover a key of the visitor and a limited credit of the operator" do
    terms = page("terms")
    assert terms =~ "asks for a provider key that you supply"
    assert terms =~ "includes a limited AI credit"
    assert terms =~ "going on needs a key of the network"
  end

  test "LT2 what is published is shown with the operator in place, with no restart" do
    publish(%{
      operator_name: "Estudio Nave",
      operator_contact: "legal@estudio.example",
      terms_en: "Run by {{operator}}. [Write](mailto:{{contact}}) or see {{contact}}.",
      privacy_en: "Ask **{{operator}}**."
    })

    assert Legal.published?()
    terms = page("terms")
    refute terms =~ @notice
    assert terms =~ "Run by Estudio Nave."
    assert terms =~ ~s(href="mailto:legal@estudio.example")
    assert terms =~ "see legal@estudio.example."
    assert page("privacy") =~ "Ask <strong>Estudio Nave</strong>."

    publish(%{terms_en: "Second text."})
    assert page("terms") =~ "Second text."
  end

  test "LT7 Spanish only in the terms: the terms in Spanish, the privacy policy in English" do
    publish(%{
      terms_en: "English terms.",
      terms_es: "Condiciones en castellano.",
      privacy_en: "English privacy."
    })

    assert page("terms") =~ "Condiciones en castellano."
    assert page("privacy") =~ "English privacy."
    assert page(english(), "terms") =~ "English terms."
  end

  test "LT8 AUTH17 headings, lists, bold and links are shown, and HTML is text" do
    publish(%{
      terms_en: """
      # Uso

      Una frase
      en dos líneas con **peso** y [un enlace](https://example.com/a).

      - uno
      - dos

      <script>alert(1)</script> [malo](javascript:alert(1))
      """
    })

    html = page("terms")
    assert html =~ ~r{<h2[^>]*>\s*Uso\s*</h2>}

    assert html =~
             "Una frase en dos líneas con <strong>peso</strong> y <a href=\"https://example.com/a\""

    assert html =~ "un enlace</a>."
    assert html =~ ~r{<li>\s*uno\s*</li>}
    assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
    refute html =~ "<script>alert"
    refute html =~ ~s(href="javascript)
  end

  test "LT8 HTML and javascript links in the name or the contact are shown as text" do
    publish(%{
      operator_name: ~s|<img src=x onerror=alert(1)> [a](javascript:alert(1)) **b** {{contact}}|,
      operator_contact: "https://estudio.example/**x**[c](mailto:d)",
      terms_en: "## {{operator}}\n\n{{operator}} - {{contact}}",
      privacy_en: "[w]({{contact}})"
    })

    terms = page("terms")
    refute terms =~ "<img src=x"
    assert terms =~ "&lt;img src=x onerror=alert(1)&gt;"
    assert terms =~ "[a](javascript:alert(1)) **b** {{contact}}"
    assert terms =~ "https://estudio.example/**x**[c](mailto:d)"
    refute terms =~ ~s(href="javascript)
    refute terms =~ "<strong>"
    refute page("privacy") =~ ~s|href="https://estudio.example|
  end

  test "LT2 the texts shown carry their publication and a hash of the two" do
    default = Legal.shown("es")
    assert %{number: nil, terms: %{locale: "en"}, privacy: %{locale: "en"}} = default
    assert default.terms.text =~ "the operator of this server"

    assert default.hash ==
             :crypto.hash(:sha256, [default.terms.text, 0, default.privacy.text])
             |> Base.encode16(case: :lower)

    publish(%{terms_es: "Condiciones de {{operator}}."})
    published = Legal.shown("es")
    assert %{number: 1, terms: %{locale: "es", text: "Condiciones de Estudio Nave."}} = published
    assert published.privacy.locale == "en"
    assert published.hash != default.hash
    assert Legal.shown("en").hash != published.hash
  end

  test "LT10 the sign-in page links to both texts, with registration closed" do
    html = build_conn() |> get("/log-in") |> html_response(200)
    assert html =~ ~s(href="/legal/terms")
    assert html =~ ~s(href="/legal/privacy")
  end
end
