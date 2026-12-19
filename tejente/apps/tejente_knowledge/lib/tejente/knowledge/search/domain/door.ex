defmodule Tejente.Knowledge.Search.Domain.Door do
  @moduledoc """
  A door: what an actor who cannot read a `discoverable` area gets (DS2, DS3, DS7, ADR-068). Pure.

  A door says that the area exists, who owns it and that there is knowledge about the question. It never
  says anything of the knowledge: no text, no excerpt, no claim id, no score, no count, no type, no state
  and no date. One door per area, at most; the list is sorted by area id so the same question always
  opens the same doors in the same order.
  """
  alias Tejente.Knowledge.Shared.Domain.Area

  @notice "There is knowledge about this question in this area; its content is not shown."

  @guidance "There is knowledge about this question in an area you cannot read (see `doors`): its " <>
              "content is not shown. Say that it exists and who owns it, never guess or infer what it " <>
              "says, and do not present the results as the answer. If the question matters, leave a gap " <>
              "for its owner with report_gap (suggestedArea: the area id) so they can cover it, or ask " <>
              "for access with the access tool (action request, the area id and your reason)."

  @doc "The fixed sentence every door carries."
  @spec notice() :: String.t()
  def notice, do: @notice

  @doc "What an agent must do with the doors of an answer, in English."
  @spec guidance() :: String.t()
  def guidance, do: @guidance

  @doc """
  The doors of the areas in `hit_areas` (the areas whose claims matched), one per area and sorted by id.
  """
  @spec of([Area.t()], [String.t()]) :: [map()]
  def of(areas, hit_areas) do
    areas
    |> Enum.filter(&(&1.id in hit_areas))
    |> Enum.sort_by(& &1.id)
    |> Enum.map(&door/1)
  end

  @doc """
  How an area that is a door for the actor is listed: its name, its description when it has one, its
  owner and the mark `discoverable`. No counts, no policy, no content.
  """
  @spec view(Area.t(), non_neg_integer()) :: map()
  def view(%Area{} = area, level) do
    view = %{
      id: area.id,
      parent: area.parent,
      level: level,
      owner: area.owner,
      visibility: "discoverable"
    }

    if area.description, do: Map.put(view, :description, area.description), else: view
  end

  defp door(%Area{} = area) do
    door = %{area: area.id, owner: area.owner, visibility: "discoverable", notice: @notice}

    if area.description, do: Map.put(door, :description, area.description), else: door
  end
end
