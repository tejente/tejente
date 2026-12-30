defmodule TejenteWeb.ContrastTest do
  # F8b (WCAG 2.1 AA): the contrast of every colour pair of the Cajetin stylesheet, and the rules of the
  # stylesheet that a test can read: touch targets of 44 px on a phone, a visible focus ring and no motion
  # for people who ask for less. The tests read `assets/css/app.css` as text, with no dependency.
  use ExUnit.Case, async: true

  @css_path Path.expand("../../assets/css/app.css", __DIR__)
  @pages_path Path.expand("../../lib/tejente_web/oauth/pages.ex", __DIR__)
  @css File.read!(@css_path)
  @pages File.read!(@pages_path)

  # The width the redesign is reviewed at on a phone.
  @phone 390

  # ── colours ──────────────────────────────────────────────────────────────────────────────────

  # `--name: #hex;` of :root
  @tokens Regex.scan(~r/(--cj-[a-z-]+):\s*(#[0-9a-fA-F]{6});/, @css)
          |> Map.new(fn [_, name, hex] -> {name, String.downcase(hex)} end)

  defp color("--" <> _ = token), do: Map.fetch!(@tokens, token)
  defp color("#" <> _ = hex), do: String.downcase(hex)

  defp luminance(hex) do
    "#" <> digits = color(hex)

    [r, g, b] =
      for <<c::binary-2 <- digits>> do
        v = String.to_integer(c, 16) / 255
        if v <= 0.03928, do: v / 12.92, else: :math.pow((v + 0.055) / 1.055, 2.4)
      end

    0.2126 * r + 0.7152 * g + 0.0722 * b
  end

  defp ratio(fg, bg) do
    [a, b] = Enum.sort([luminance(fg), luminance(bg)], :desc)
    (a + 0.05) / (b + 0.05)
  end

  # Text (4.5:1) of the Cajetin screens: {what, foreground, background}
  @text [
    {"body text", "--cj-ink", "--cj-page"},
    {"body text on a card", "--cj-ink", "#ffffff"},
    {"text on a selected row", "--cj-ink", "--cj-selected"},
    {"muted text", "--cj-muted", "--cj-page"},
    {"muted text on a card", "--cj-muted", "#ffffff"},
    {"muted text on a selected row", "--cj-muted", "--cj-selected"},
    {"muted text on the cost editor", "--cj-muted", "#f7f8fa"},
    {"muted text on a read-only field", "--cj-muted", "--cj-page"},
    {"muted text on an expired mark", "--cj-muted", "#e5e7ea"},
    {"link on a card", "--cj-action", "#ffffff"},
    {"link on the page", "--cj-action", "--cj-page"},
    {"link on a selected row", "--cj-action", "--cj-selected"},
    {"link on an info band", "--cj-action", "--cj-info"},
    {"link on hover, on a card", "--cj-action-hover", "#ffffff"},
    {"link on hover, on the page", "--cj-action-hover", "--cj-page"},
    {"link on hover, on a selected row", "--cj-action-hover", "--cj-selected"},
    {"button", "#ffffff", "--cj-action"},
    {"button on hover", "#ffffff", "--cj-action-hover"},
    {"danger button", "#ffffff", "--cj-danger"},
    {"active nav item, count and avatar", "#ffffff", "--cj-ink"},
    {"outlined danger button", "--cj-danger", "#ffffff"},
    {"info band", "--cj-info-ink", "--cj-info"},
    {"danger notice", "--cj-danger", "--cj-danger-bg"},
    {"state: active", "#0f5c36", "#e3f3e9"},
    {"state: warning and read-only band", "#6e4300", "#ffedc7"},
    {"urgent text and over-budget note", "#6e4300", "#ffffff"},
    {"state: to do", "#1a2f8f", "#e2e8fb"},
    {"state: expired", "#3a434c", "#e5e7ea"},
    {"instance menu: failed notice", "#8a1c17", "#fde2e1"},
    {"instance menu: state strip, ok", "#0f5c36", "#ffffff"},
    {"instance menu: state strip, failed", "#8a1c17", "#ffffff"},
    {"selection bar, quiet text", "#c3c9d1", "--cj-ink"},
    {"tick of a done step of the onboarding", "#4bd9cb", "--cj-ink"},
    {"registration aside, copy", "#c9d0d8", "--cj-ink"},
    {"registration aside, labels", "#aeb8c3", "--cj-ink"},
    {"the OAuth pages: muted text", "#54687a", "#f4f6f8"},
    {"the OAuth pages: muted text on the fieldset", "#54687a", "#ffffff"},
    {"the OAuth pages: warning", "#9a5b00", "#ffffff"},
    {"the OAuth pages: error", "#8a1f17", "#fdecea"},
    {"the OAuth pages: text", "#14202b", "#f4f6f8"},
    {"the OAuth pages: button", "#ffffff", "#14202b"},
    {"the OAuth pages: link", "#1d5fd1", "#f4f6f8"},
    {"the OAuth pages: link on the fieldset", "#1d5fd1", "#ffffff"}
  ]

  # Components and graphics (3:1): the focus ring, the edges that mark a control and the bars of the costs.
  @graphics [
    {"focus ring on a card", "--cj-action", "#ffffff"},
    {"focus ring on the page", "--cj-action", "--cj-page"},
    {"focus ring on a selected row", "--cj-action", "--cj-selected"},
    {"focus ring on the selection bar", "--cj-action", "--cj-ink"},
    {"field edge", "--cj-ink", "#ffffff"},
    {"edge and line of a done step of the onboarding", "#17979a", "--cj-ink"},
    {"daily cost bar", "--cj-brand", "#ffffff"},
    {"daily cost bar at the weekend", "#7b8794", "#ffffff"},
    {"share bar of the costs", "--cj-brand", "--cj-page"},
    {"budget bar", "--cj-ink", "#ffffff"},
    {"budget bar over the limit", "#6e4300", "#ffffff"},
    {"the OAuth pages: focus ring", "#1d5fd1", "#f4f6f8"},
    {"the OAuth pages: field edge", "#6b7f91", "#f4f6f8"},
    {"the OAuth pages: field edge on the fieldset", "#6b7f91", "#ffffff"}
  ]

  # Out of the audit by design: `rgba(...)` values (the hairlines on the ink aside of the registration card and the
  # backdrop of the work dialog) are borders and veils, not text, and their contrast depends on what is under them;
  # and `opacity` on a disabled control (`.cj-choice[aria-disabled]`, `.cj-pill:disabled`), because WCAG 1.4.3 gives
  # inactive components no minimum. The test below only reads `#hex` colours, so both pass unseen: keep text out of
  # `rgba(...)` and never use `opacity` on an enabled control.
  #
  # Colours that are not read as text nor as the edge of a control, with the reason.
  @exempt %{
    "#9aa4b2" => "disabled button (WCAG 1.4.3: inactive components have no minimum)",
    "#c3c9d1" =>
      "soft rule between rows (decoration), and quiet text on the selection bar (a pair above)",
    "#d7e0e7" =>
      "border of the fieldset of the OAuth consent page (decoration; its content is audited)"
  }

  test "AX1 every text pair of the screens has at least 4.5:1 contrast (WCAG AA)" do
    failing = for {what, fg, bg} <- @text, ratio(fg, bg) < 4.5, do: {what, fg, bg, ratio(fg, bg)}
    assert failing == []
  end

  test "AX1 every pair of a graphic or a control has at least 3:1 contrast (WCAG AA 1.4.11)" do
    failing =
      for {what, fg, bg} <- @graphics, ratio(fg, bg) < 3.0, do: {what, fg, bg, ratio(fg, bg)}

    assert failing == []
  end

  test "AX1 every colour of the stylesheet and of the OAuth pages is in an audited pair" do
    audited =
      for {_, fg, bg} <- @text ++ @graphics, c <- [fg, bg], into: MapSet.new(), do: color(c)

    in_use =
      (@css <> @pages)
      |> strip_comments()
      |> then(&Regex.scan(~r/#[0-9a-fA-F]{6}\b|(?<![\w&-])#[0-9a-fA-F]{3}\b/, &1))
      |> List.flatten()
      |> Enum.map(&normalise/1)
      |> MapSet.new()

    unknown =
      in_use
      |> Enum.reject(&(MapSet.member?(audited, &1) or Map.has_key?(@exempt, &1)))
      |> Enum.sort()

    assert unknown == [],
           "add the pair of each colour to @text or @graphics in this test (or explain it in @exempt): #{inspect(unknown)}"
  end

  test "AX1 the canvas behind the screens is the page grey, as it was under daisyUI's base colour" do
    assert Enum.any?(
             rules(),
             &(&1.selectors == ["html"] and &1.body["background"] == "var(--cj-page)")
           )
  end

  test "AX1 the old low-contrast weekend grey is gone" do
    refute @css =~ "#8a97a6"
  end

  defp normalise("#" <> <<a, b, c>>), do: String.downcase("#" <> <<a, a, b, b, c, c>>)
  defp normalise(hex), do: String.downcase(hex)

  # ── a small reader of the stylesheet ─────────────────────────────────────────────────────────

  defp strip_comments(css), do: Regex.replace(~r{/\*.*?\*/}s, css, "")

  # [%{media: nil | binary, selectors: [binary], body: %{prop => value}}]
  defp rules do
    @css
    |> strip_comments()
    |> then(&Regex.replace(~r/^@(import|source|plugin|custom-variant)[^;{]*;/m, &1, ""))
    |> parse(nil)
  end

  defp parse(css, media) do
    case :binary.split(css, "{") do
      [_rest] ->
        []

      [prelude, rest] ->
        {inner, after_block} = block(rest)
        prelude = String.trim(prelude)

        cond do
          String.starts_with?(prelude, "@media") ->
            parse(inner, prelude) ++ parse(after_block, media)

          String.starts_with?(prelude, "@") ->
            parse(after_block, media)

          true ->
            rule = %{
              media: media,
              selectors: prelude |> String.split(",") |> Enum.map(&String.trim/1),
              body: declarations(inner)
            }

            [rule | parse(after_block, media)]
        end
    end
  end

  # the text up to the matching `}` and what follows it
  defp block(css), do: block(css, 1, [])

  defp block(<<"{", rest::binary>>, depth, acc), do: block(rest, depth + 1, ["{" | acc])

  defp block(<<"}", rest::binary>>, 1, acc),
    do: {acc |> Enum.reverse() |> IO.iodata_to_binary(), rest}

  defp block(<<"}", rest::binary>>, depth, acc), do: block(rest, depth - 1, ["}" | acc])
  defp block(<<c, rest::binary>>, depth, acc), do: block(rest, depth, [<<c>> | acc])
  defp block(<<>>, _depth, acc), do: {acc |> Enum.reverse() |> IO.iodata_to_binary(), ""}

  defp declarations(body) do
    body
    |> String.split(";")
    |> Enum.flat_map(fn decl ->
      case String.split(decl, ":", parts: 2) do
        [prop, value] -> [{String.trim(prop), String.trim(value)}]
        _ -> []
      end
    end)
    |> Map.new()
  end

  # does the media query of a rule apply on a screen of `width` px?
  defp applies?(nil, _width), do: true

  defp applies?("@media " <> query, width) do
    cond do
      query =~ "prefers-reduced-motion" ->
        false

      match = Regex.run(~r/max-width:\s*(\d+)px/, query) ->
        width <= String.to_integer(hd(tl(match)))

      match = Regex.run(~r/min-width:\s*(\d+)px/, query) ->
        width >= String.to_integer(hd(tl(match)))

      true ->
        false
    end
  end

  defp px(nil), do: 0

  defp px(value) do
    case Regex.run(~r/^(\d+(?:\.\d+)?)px$/, value) do
      [_, n] -> String.to_float(if String.contains?(n, "."), do: n, else: n <> ".0")
      _ -> 0
    end
  end

  # the tallest `height`/`min-height` that any rule gives to something that matches `fragment`
  defp phone_height(fragment) do
    # the fragment must be the subject of the selector (its end, before any pseudo-class), not an ancestor
    re = Regex.compile!(Regex.escape(fragment) <> "(?::[\\w-]+(?:\\([^)]*\\))?)*$")

    rules()
    |> Enum.filter(&(applies?(&1.media, @phone) and Enum.any?(&1.selectors, fn s -> s =~ re end)))
    |> Enum.flat_map(&[px(&1.body["height"]), px(&1.body["min-height"])])
    |> Enum.max(fn -> 0 end)
  end

  # ── touch targets ────────────────────────────────────────────────────────────────────────────

  # Buttons, links of a row and the rows that hold a checkbox or a radio: 44 px on a phone (WCAG 2.5.5).
  @targets [
    ".cj-btn",
    ".cj-btn-quiet",
    ".cj-btn-ghost",
    ".cj-tab",
    ".cj-w-seg",
    ".cj-pill",
    ".cj-chip-btn",
    ".cj-filter-chip",
    ".cj-notice-close",
    ".cj-list-summary",
    ".cj-w-tile",
    ".cj-tile",
    ".cj-choice",
    ".cj-list-leading",
    ".cj-check-hit",
    ".cj-main > a",
    ".cj-menu-tile",
    ".cj-entry-row a",
    ".cj-menu-btn",
    ".cj-lang-button",
    ".cj-lang-menu button",
    ".cj-row > a",
    ".cj-actions > a",
    ".cj-cell > a",
    ~S|.cj input:not([type="checkbox"]):not([type="radio"]):not([type="hidden"])|,
    ".cj-table a",
    ~S|.cj label:has(> input[type="checkbox"])|,
    ".cj-search button",
    ".cj-search input",
    ".cj-nav a",
    ".cj-field input",
    ".cj-field select",
    ".cj-field textarea",
    ".cj-reason input",
    ".cj-notice label",
    ".cj summary",
    ".cj-account",
    ".cj-netname",
    ".cj-brand"
  ]

  test "AX3 every button, row link and checkbox row is at least 44 px tall on a phone" do
    short = for target <- @targets, phone_height(target) < 44, do: {target, phone_height(target)}
    assert short == []
  end

  # ── focus ────────────────────────────────────────────────────────────────────────────────────

  test "AX3 every interactive element of a screen shows a focus ring of at least 3 px" do
    ring =
      Enum.find(rules(), &(".cj *:focus-visible" in &1.selectors))

    assert ring, "no `.cj *:focus-visible` rule"
    assert ring.body["outline"] =~ ~r/^[3-9]px solid var\(--cj-action\)/
    refute @css =~ ~r/outline:\s*(none|0)\b/
    refute @css =~ ~r/outline-style:\s*none/
  end

  test "AX3 the OAuth pages keep the browser's focus ring" do
    refute @pages =~ ~r/outline:\s*(none|0)\b/
  end

  # ── motion ───────────────────────────────────────────────────────────────────────────────────

  defp motion?(%{body: body}),
    do: Enum.any?(body, fn {prop, _} -> prop =~ ~r/^(animation|transition)/ end)

  test "AX4 with prefers-reduced-motion: reduce nothing animates nor transitions" do
    reduced =
      Enum.filter(rules(), &(&1.media && &1.media =~ "prefers-reduced-motion: reduce"))

    all = Enum.find(reduced, &("*" in &1.selectors))
    assert all, "no `*` rule inside @media (prefers-reduced-motion: reduce)"
    assert all.body["animation"] =~ "none"
    assert all.body["transition"] =~ "none"
    assert all.body["animation"] =~ "!important"
    assert all.body["transition"] =~ "!important"
    assert "*::before" in all.selectors and "*::after" in all.selectors
  end

  test "AX4 every animation and transition is declared only for prefers-reduced-motion: no-preference" do
    loose =
      for rule <- rules(),
          motion?(rule),
          rule.media == nil or not (rule.media =~ "prefers-reduced-motion"),
          do: rule.selectors

    assert loose == []
  end

  test "AX4 nothing scrolls smoothly unless the person allows motion" do
    refute @css =~ "scroll-behavior: smooth"
  end

  # ── a summary keeps its triangle ─────────────────────────────────────────────────────────────

  test "AX3 a summary is never made flex or block: it keeps its disclosure triangle" do
    summaries =
      for rule <- rules(),
          Enum.any?(rule.selectors, &(&1 =~ ~r/(^|[\s>])summary([:\s]|$)/)),
          do: rule

    assert summaries != []

    for rule <- summaries, display = rule.body["display"] do
      assert display == "list-item", "#{inspect(rule.selectors)} sets display: #{display}"
    end
  end

  # ── no horizontal overflow ───────────────────────────────────────────────────────────────────

  @lib Path.expand("../../lib/tejente_web", __DIR__)

  test "AX5 every table of a screen sits in a scrolling wrapper, so a phone never scrolls the page" do
    bare =
      for file <- Path.wildcard(Path.join(@lib, "**/*.ex")),
          source = File.read!(file),
          {pos, _} <- Regex.scan(~r/<table\b/, source, return: :index) |> Enum.map(&hd/1),
          not wrapped?(binary_part(source, 0, pos)),
          do:
            Path.relative_to(file, @lib) <>
              ":" <> to_string(length(String.split(binary_part(source, 0, pos), "\n")))

    assert bare == []
  end

  # the nearest wrapper before the table is still open (no closing div between them)
  defp wrapped?(before) do
    case Regex.scan(~r/class="(?:cj-table-wrap|cj-scroll)[^"]*"/, before, return: :index) do
      [] ->
        false

      found ->
        {start, _} = found |> List.last() |> hd()
        between = binary_part(before, start, byte_size(before) - start)
        not (between =~ "</div>" or between =~ "</section>")
    end
  end
end
