defmodule Tejente.Networks.Settings.Domain.RoleUsage do
  @moduledoc """
  Which roles an area list names and where: as the owner, as the steward, or as the target of a delegation
  of its policy. Only `role:*` count (a delegation may also name an actor). Pure.
  """
  @role ~r/^role:[a-z0-9][a-z0-9-]*$/

  @type usage :: %{owned: [String.t()], stewarded: [String.t()], delegated: [String.t()]}

  @doc "`%{role => %{owned: [area ids], stewarded: [area ids], delegated: [area ids]}}`, each area once per way."
  @spec by_role([map()]) :: %{String.t() => usage()}
  def by_role(areas) do
    Enum.reduce(areas, %{}, fn area, acc ->
      acc
      |> add(area["owner"], :owned, area["id"])
      |> add(area["steward"], :stewarded, area["id"])
      |> delegations(area)
    end)
  end

  @doc "Every role the area names (owner, steward, delegations), once."
  @spec roles_of(map()) :: [String.t()]
  def roles_of(area) do
    ([area["owner"], area["steward"]] ++ delegates(area))
    |> Enum.filter(&role?/1)
    |> Enum.uniq()
  end

  @spec role?(term()) :: boolean()
  def role?(value), do: is_binary(value) and Regex.match?(@role, value)

  defp delegations(acc, area) do
    area
    |> delegates()
    |> Enum.filter(&role?/1)
    |> Enum.uniq()
    |> Enum.reduce(acc, &add(&2, &1, :delegated, area["id"]))
  end

  defp delegates(%{"policy" => %{"delegations" => rules}}) when is_list(rules),
    do: Enum.map(rules, &(is_map(&1) && &1["to"]))

  defp delegates(_area), do: []

  defp add(acc, role, key, area_id) do
    if role?(role) do
      empty = %{owned: [], stewarded: [], delegated: []}

      Map.update(
        acc,
        role,
        Map.put(empty, key, [area_id]),
        &Map.update!(&1, key, fn l -> l ++ [area_id] end)
      )
    else
      acc
    end
  end
end
