defmodule Tejente.Knowledge.Shared.Domain.AreaTree do
  @moduledoc """
  Area tree rules (ADR-012): a child area is never less
  restrictive than its parent in visibility (public < internal < any custom
  audience) or in forbidden data, every parent exists, and there is no cycle.
  Adapters call it when they load a network's settings.
  """

  @type area :: %{
          required(:id) => String.t(),
          required(:parent) => String.t() | nil,
          required(:policy) => %{default_visibility: String.t(), forbidden_data: [String.t()]},
          optional(atom()) => term()
        }
  @type violation :: %{area: String.t(), message: String.t()}

  @spec validate([area()]) :: [violation()]
  def validate(areas) do
    by_id = Map.new(areas, &{&1.id, &1})
    Enum.flat_map(areas, &violations(&1, by_id))
  end

  defp violations(%{parent: nil}, _by_id), do: []

  defp violations(area, by_id) do
    case Map.fetch(by_id, area.parent) do
      :error ->
        [%{area: area.id, message: "unknown parent #{area.parent}"}]

      {:ok, parent} ->
        visibility(area, parent) ++ forbidden(area, parent) ++ cycle(area, parent, by_id)
    end
  end

  defp visibility(area, parent) do
    cv = area.policy.default_visibility
    pv = parent.policy.default_visibility

    if rank(cv) < rank(pv) or (rank(cv) == 2 and rank(pv) == 2 and cv != pv),
      do: [
        %{
          area: area.id,
          message: ~s(visibility "#{cv}" is less restrictive than parent's "#{pv}")
        }
      ],
      else: []
  end

  defp forbidden(area, parent) do
    case Enum.reject(parent.policy.forbidden_data, &(&1 in area.policy.forbidden_data)) do
      [] -> []
      missing -> [%{area: area.id, message: "must also forbid #{Enum.join(missing, ", ")}"}]
    end
  end

  defp cycle(area, parent, by_id) do
    if cycle?(parent, MapSet.new([area.id]), by_id),
      do: [%{area: area.id, message: "cycle in the area tree"}],
      else: []
  end

  defp cycle?(nil, _seen, _by_id), do: false

  defp cycle?(x, seen, by_id) do
    cond do
      MapSet.member?(seen, x.id) -> true
      x.parent == nil -> false
      true -> cycle?(Map.get(by_id, x.parent), MapSet.put(seen, x.id), by_id)
    end
  end

  defp rank("public"), do: 0
  defp rank("internal"), do: 1
  defp rank(_custom), do: 2
end
