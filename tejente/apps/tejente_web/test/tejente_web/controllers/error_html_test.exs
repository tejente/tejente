defmodule TejenteWeb.ErrorHTMLTest do
  use TejenteWeb.Test.ConnCase, async: true

  # Bring render_to_string/4 for testing custom views
  import Phoenix.Template, only: [render_to_string: 4]

  test "renders 404.html in the cajetín shell" do
    html = render_to_string(TejenteWeb.ErrorHTML, "404", "html", [])
    assert html =~ "We could not find this page"
    assert html =~ "Back to the start"
  end

  test "I18N2 the error pages are written in the language of the process" do
    for {locale, not_found, failed, back} <- [
          {"en", "We could not find this page", "Something went wrong", "Back to the start"},
          {"es", "No encontramos esta página", "Algo ha fallado", "Volver al inicio"}
        ] do
      Gettext.with_locale(TejenteWeb.Gettext, locale, fn ->
        html = render_to_string(TejenteWeb.ErrorHTML, "404", "html", [])
        assert html =~ not_found and html =~ back
        html = render_to_string(TejenteWeb.ErrorHTML, "500", "html", [])
        assert html =~ failed and html =~ back
      end)
    end
  end

  test "renders 500.html in the cajetín shell" do
    html = render_to_string(TejenteWeb.ErrorHTML, "500", "html", [])
    assert html =~ "Something went wrong"
    assert html =~ "Back to the start"
  end
end
