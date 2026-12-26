defmodule TejenteWeb.AccessibilityTest do
  # WB16: the screens work on a phone and read well: viewport and collapse rules, landmarks, and the
  # contrast of every state colour pair (WCAG AA 4.5:1).
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.WebHelpers

  @css File.read!(Path.expand("../../assets/css/app.css", __DIR__))

  # foreground / background of each `.cj-*` state class and of the header chips
  @pairs [
    {"#0f5c36", "#e3f3e9"},
    {"#6e4300", "#ffedc7"},
    {"#1a2f8f", "#e2e8fb"},
    {"#3a434c", "#e5e7ea"},
    {"#7f1d1d", "#fde2e2"},
    {"#101418", "#eef0f3"},
    {"#4a5560", "#eef0f3"},
    {"#ffffff", "#0f6e72"},
    {"#ffffff", "#0a5256"},
    {"#ffffff", "#7f1d1d"},
    {"#0f6e72", "#eef0f3"},
    {"#0f6e72", "#e0f4f2"}
  ]

  defp luminance("#" <> hex) do
    [r, g, b] =
      for <<c::binary-2 <- hex>> do
        v = String.to_integer(c, 16) / 255
        if v <= 0.03928, do: v / 12.92, else: :math.pow((v + 0.055) / 1.055, 2.4)
      end

    0.2126 * r + 0.7152 * g + 0.0722 * b
  end

  defp ratio({fg, bg}) do
    [a, b] = Enum.sort([luminance(fg), luminance(bg)], :desc)
    (a + 0.05) / (b + 0.05)
  end

  test "WB16 every state colour pair has at least 4.5:1 contrast" do
    for pair <- @pairs, do: assert(ratio(pair) >= 4.5, "#{inspect(pair)} has #{ratio(pair)}")
  end

  test "WB16 the brand teal is the action colour and the old blue is gone" do
    assert @css =~ "--cj-action: #0f6e72;"
    assert @css =~ "--cj-action-hover: #0a5256;"
    refute @css =~ "#1f3fbf"
    refute @css =~ "--cj-blue"
    refute @css =~ "var(--cj-todo)"
  end

  test "WB16 a quiet button that is a link keeps the action colour on white" do
    assert @css =~ ".cj a.cj-btn-quiet { color: var(--cj-action); }"
  end

  test "WB16 the stylesheet collapses the layout on narrow screens and the states carry words" do
    assert @css =~ "@media (max-width: 560px)"
    refute @css =~ "position: fixed; bottom: 0"
  end

  test "UX5 on a phone the word Language leaves the sight, not the name of the button" do
    [rule] = Regex.run(~r/\.cj-langdrop \.cj-net-label \{[^}]*\}/, @css)
    refute rule =~ "display: none"
    assert rule =~ "position: absolute"
    assert rule =~ "clip: rect(0, 0, 0, 0)"
  end

  test "WB16 a network screen has a viewport, landmarks, one h1 and a labelled way to the menu",
       %{
         conn: conn
       } do
    %{conn: conn} = WebHelpers.network_with_members(conn, "estudio")

    html =
      conn |> put_req_header("accept-language", "es") |> get("/n/estudio") |> html_response(200)

    assert html =~ ~s(name="viewport" content="width=device-width, initial-scale=1")
    assert html =~ ~r/<html[^>]* lang="es"/
    assert html =~ "<main"
    assert html =~ ~s(aria-label="Ir al menú")
    assert length(Regex.scan(~r/<h1[ >]/, html)) == 1
  end

  test "WB16 the network name is a labelled link to the picker", %{conn: conn} do
    %{conn: conn} = WebHelpers.network_with_members(conn, "estudio")
    html = conn |> get("/n/estudio") |> html_response(200)

    assert html =~ ~s(aria-label="Red actual: estudio. Cambiar de red")
    assert html =~ ~s(href="/networks?todas=1")
    assert html =~ ~s(aria-label="ana: ajustes de la cuenta")
  end
end
