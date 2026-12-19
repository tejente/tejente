defmodule TejenteWeb.UserAgentLabel do
  @moduledoc """
  What a person reads about one of their sessions (AUTH16): the browser and the system, in plain words
  ("Safari on macOS"), made from the `User-Agent` the browser sent. It is a label, not a fingerprint: the
  order of the checks matters (Edge and Chrome both say Safari) and what is not recognised says so.
  """
  use Gettext, backend: TejenteWeb.Gettext

  @browsers [
    {~r/Edg(e|A|iOS)?\//, "Edge"},
    {~r/OPR\/|Opera/, "Opera"},
    {~r/Firefox|FxiOS/, "Firefox"},
    {~r/Chrome|CriOS|Chromium/, "Chrome"},
    {~r/Safari/, "Safari"}
  ]
  @systems [
    {~r/iPhone|iPad|iPod/, "iOS"},
    {~r/Android/, "Android"},
    {~r/Windows/, "Windows"},
    {~r/Mac OS X|Macintosh/, "macOS"},
    {~r/CrOS/, "ChromeOS"},
    {~r/Linux/, "Linux"}
  ]

  @spec label(String.t() | nil) :: String.t()
  def label(nil), do: gettext("Unidentified browser")

  def label(agent) when is_binary(agent) do
    case {first(@browsers, agent), first(@systems, agent)} do
      {nil, nil} -> gettext("Unidentified browser")
      {browser, nil} -> browser
      {nil, system} -> gettext("Browser on %{system}", system: system)
      {browser, system} -> gettext("%{browser} on %{system}", browser: browser, system: system)
    end
  end

  defp first(table, agent),
    do: Enum.find_value(table, fn {re, name} -> Regex.match?(re, agent) && name end)
end
