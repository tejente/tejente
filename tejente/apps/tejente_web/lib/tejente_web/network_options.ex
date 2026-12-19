defmodule TejenteWeb.NetworkOptions do
  @moduledoc """
  The values the admin can choose for the whole network (NS2), with their labels in the language of the
  person: the screen «Network settings» offers all of them, the form that creates an area offers the expiry
  and the write policy. The domain (`NetworkDefaults`) decides which values are valid; these are only their
  words, so they are built on each call (the language is the one of the process).
  """
  use Gettext, backend: TejenteWeb.Gettext

  def ttl do
    [
      {"P6M", gettext("6 months")},
      {"P1Y", gettext("1 year")},
      {"P2Y", gettext("2 years")},
      {"never", gettext("Never")}
    ]
  end

  def level do
    [
      {"open", gettext("Published at once")},
      {"reviewed", gettext("Reviewed by whoever answers")},
      {"protected", gettext("Protected: official source and review")}
    ]
  end

  def escalation do
    for days <- [2, 3, 5, 7], do: {"P#{days}D", ngettext("%{count} day", "%{count} days", days)}
  end

  def warning do
    [
      {"P7D", gettext("7 days before")},
      {"P14D", gettext("14 days before")},
      {"P30D", gettext("30 days before")}
    ]
  end

  @doc "The expiry offered when creating an area: the network's, except «nunca», which writes no expiry."
  @spec area_ttl(String.t() | nil) :: String.t()
  def area_ttl(ttl) when ttl in ["P6M", "P1Y", "P2Y"], do: ttl
  def area_ttl(_ttl), do: ""

  @doc "The write policy offered when creating an area: the network's, else the one the form always had."
  @spec area_level(String.t() | nil) :: String.t()
  def area_level(level) when level in ["open", "reviewed", "protected"], do: level
  def area_level(_level), do: "reviewed"
end
