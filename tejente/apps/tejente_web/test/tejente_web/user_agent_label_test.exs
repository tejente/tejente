defmodule TejenteWeb.UserAgentLabelTest do
  # AUTH16: a session is told apart by its browser and system, in plain words.
  use ExUnit.Case, async: true

  alias TejenteWeb.UserAgentLabel

  @cases [
    {"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.0 Safari/605.1.15",
     "Safari on macOS"},
    {"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile/15E148 Safari/604.1",
     "Safari on iOS"},
    {"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0 Safari/537.36",
     "Chrome on Windows"},
    {"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0 Safari/537.36 Edg/120.0",
     "Edge on Windows"},
    {"Mozilla/5.0 (X11; Linux x86_64; rv:121.0) Gecko/20100101 Firefox/121.0",
     "Firefox on Linux"},
    {"Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36",
     "Chrome on Android"},
    {"curl/8.4.0", "Unidentified browser"},
    {"", "Unidentified browser"}
  ]

  for {agent, label} <- @cases do
    test "AUTH16 #{label}: #{String.slice(agent, 0, 40)}" do
      assert UserAgentLabel.label(unquote(agent)) == unquote(label)
    end
  end

  test "AUTH16 a session with no browser recorded says so" do
    assert UserAgentLabel.label(nil) == "Unidentified browser"
  end

  test "I18N the label is written in the active language" do
    TejenteWeb.Locale.put("es")

    assert UserAgentLabel.label("Mozilla/5.0 (Windows NT 10.0) Chrome/120.0 Safari/537.36") ==
             "Chrome en Windows"

    assert UserAgentLabel.label(nil) == "Navegador sin identificar"
  end
end
