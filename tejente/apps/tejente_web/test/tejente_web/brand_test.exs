defmodule TejenteWeb.BrandTest do
  # The Tejente brand (design/DESIGN_BRIEF.md): one brand cell with logo and name, the page title
  # and the favicon.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.WebHelpers

  defp assert_brand(html) do
    assert html =~ ~r{<img[^>]+src="/images/tejente\.svg"[^>]*alt=""}
    assert html =~ "TEJENTE"
  end

  test "sign-in and registration show the brand, the title and the favicon" do
    {invited, _token} = TejenteWeb.Test.AuthHelpers.invited(build_conn())

    for {conn, path} <- [{build_conn(), "/"}, {build_conn(), "/log-in"}, {invited, "/register"}] do
      html = conn |> get(path) |> html_response(200)

      assert_brand(html)
      assert html =~ "· Tejente</title>"
      assert html =~ ~s(<link rel="icon" type="image/svg+xml" href="/favicon.svg")
    end
  end

  test "a network screen shows the brand in its header", %{conn: conn} do
    %{conn: conn} = WebHelpers.network_with_members(conn, "estudio")

    conn |> get("/n/estudio") |> html_response(200) |> assert_brand()
  end

  test "the logo and the favicon are served" do
    for path <- ["/images/tejente.svg", "/favicon.svg"] do
      conn = get(build_conn(), path)
      assert response(conn, 200) =~ "<svg"
    end
  end
end
