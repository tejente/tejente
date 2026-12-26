defmodule TejenteWeb.Diagrams.TextTest do
  use ExUnit.Case, async: true

  alias TejenteWeb.Diagrams.Text

  test "DG6 markup typed by a person is escaped" do
    assert Text.escape(~s|<image href="/etc/passwd"/> & 'x'|) ==
             "&lt;image href=&quot;/etc/passwd&quot;/&gt; &amp; &#39;x&#39;"
  end

  test "DG6 characters that XML does not allow are taken out" do
    assert Text.clean("a\u0000b\u0008c\u000Bd\u001Fe\uFFFEf\uFFFF g\n\th") == "abcdef g h"
    assert Text.clean(<<"ok", 0xFF, "!">>) == "ok!"
  end

  test "DG6 text is wrapped to the width, words longer than a line are broken" do
    {lines, false} = Text.wrap(String.duplicate("wholesale terms ", 20), 200, 15, 400)
    assert length(lines) > 3
    assert Enum.all?(lines, &(Text.width(&1, 15, 400) <= 200))

    {broken, false} = Text.wrap(String.duplicate("W", 100), 200, 15, 700)
    assert Enum.join(broken) == String.duplicate("W", 100)
    assert Enum.all?(broken, &(Text.width(&1, 15, 700) <= 200))
  end

  test "DG7 text beyond the lines allowed is cut with an ellipsis" do
    assert {[first, last], true} = Text.wrap(String.duplicate("word ", 200), 150, 15, 400, 2)
    assert Text.width(first, 15, 400) <= 150
    assert String.ends_with?(last, "…")
    assert Text.width(last, 15, 400) <= 150
    assert {["short"], false} = Text.wrap("short", 150, 15, 400, 1)
  end
end
