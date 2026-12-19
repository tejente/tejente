defmodule Tejente.Knowledge.Shared.Domain.GrantScope do
  @moduledoc """
  Where an access grant reaches (AR6, ADR-069), pure and the only place that says it: the granted area and
  its sub-areas, except those that close themselves, and whatever hangs below them. A sub-area closes itself
  with a narrower audience than its parent's, or with a visibility `invisible` or `discoverable` set by hand
  (`closed`), the notion of the role matrix (RP14).
  """
  alias Tejente.Knowledge.Shared.Domain.Area

  @doc "Whether a grant on `granted` covers `area`. `areas` is `%{id => Area}`."
  @spec covers?(%{String.t() => Area.t()}, Enumerable.t(), String.t(), String.t()) :: boolean()
  def covers?(areas, closed, granted, area), do: walk(areas, closed, granted, area, [])

  defp walk(_areas, _closed, granted, granted, _seen), do: true

  defp walk(areas, closed, granted, id, seen) do
    with %{parent: parent_id} when is_binary(parent_id) <- areas[id],
         false <- id in seen,
         false <- id in closed,
         %{} = parent <- areas[parent_id],
         true <- areas[id].policy.default_visibility == parent.policy.default_visibility do
      walk(areas, closed, granted, parent_id, [id | seen])
    else
      _ -> false
    end
  end

  @doc "The grants among `grants` (`%{area, level}` maps) that cover `area`."
  @spec covering(%{String.t() => Area.t()}, Enumerable.t(), [map()], String.t()) :: [map()]
  def covering(areas, closed, grants, area),
    do: Enum.filter(grants, &covers?(areas, closed, &1.area, area))
end
