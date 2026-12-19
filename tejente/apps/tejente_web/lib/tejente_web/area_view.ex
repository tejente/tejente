defmodule TejenteWeb.AreaView do
  @moduledoc """
  Small readers of an area as the configuration holds it (`%{"id", "owner", "policy", …}`), shared by the
  Áreas tab and the area editor, and the words for how an area is written.
  """

  use Gettext, backend: TejenteWeb.Gettext

  @doc "How the area is written, in a phrase."
  def how("open"), do: gettext("published at once")
  def how("protected"), do: gettext("protected: official source and review")
  def how(_), do: gettext("reviewed before publishing")

  @doc "The write policy of the area (`reviewed` when it has none of its own)."
  def level(area), do: get_in(area, ["policy", "level"]) || "reviewed"

  @doc "The areas whose parent is `parent` (`nil` for the first level)."
  def children(areas, parent), do: Enum.filter(areas, &(&1["parent"] == parent))
end
