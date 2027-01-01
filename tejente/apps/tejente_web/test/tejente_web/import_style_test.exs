defmodule TejenteWeb.ImportStyleTest do
  # NI21: rules of the stylesheet that the screens of an export and an import rest on.
  use ExUnit.Case, async: true

  @css File.read!(Path.expand("../../assets/css/app.css", __DIR__))
  @pages Path.expand("../../lib/tejente_web/live", __DIR__)

  defp rules(selector),
    do:
      ~r/^#{Regex.escape(selector)} \{([^}]*)\}/m
      |> Regex.scan(@css, capture: :all_but_first)
      |> List.flatten()

  test "NI21 both progress bars have the colours of the project, in WebKit and in Firefox" do
    for page <- ~w(network_export_live.ex network_import_live.ex) do
      assert File.read!(Path.join(@pages, page)) =~ ~r/<progress[^>]*class="cj-progress"/s
    end

    assert [bar] = rules(".cj-progress")
    assert bar =~ "appearance: none"
    assert bar =~ "background: var(--cj-rule-soft)"
    assert bar =~ "var(--cj-ink)"
    assert [track] = rules(".cj-progress::-webkit-progress-bar")
    assert track =~ "var(--cj-rule-soft)"

    for value <- ~w(.cj-progress::-webkit-progress-value .cj-progress::-moz-progress-bar) do
      assert [rule] = rules(value)
      assert rule =~ "var(--cj-action)"
    end
  end

  test "NI21 a disabled button with no fill stays grey under the pointer, a dangerous one too" do
    [selectors] =
      Regex.run(
        ~r/([^}\/]*)\{ background: transparent; color: var\(--cj-muted\); text-decoration: none; \}/,
        @css,
        capture: :all_but_first
      )

    assert selectors =~ ".cj-btn-quiet.cj-btn-danger[disabled]:hover"
    assert selectors =~ ".cj-btn-quiet.cj-btn-danger[aria-disabled=\"true\"]:hover"
  end
end
