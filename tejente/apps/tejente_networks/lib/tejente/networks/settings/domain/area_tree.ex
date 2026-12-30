defmodule Tejente.Networks.Settings.Domain.AreaTree do
  @moduledoc """
  The rules of editing a network's area tree (AR1), pure. Areas are the `network.json` maps with string
  keys (`id`, `parent`, `owner`, `steward`, `policy`, `status`). This module decides who may exist and
  what may change; the shape of a policy (levels, durations, forbidden data) is checked by the
  `AreaConfigValidator` port, whose adapter is the core's own parser, so the two can never disagree.

  Rules: ids are slugs, unique, never one that was retired (reserved), and a new one has at most `@max_id`
  characters (one made before may be longer and works as any other); a parent must exist, must not be
  retiring and the tree is at most `@max_depth` deep; the id and the parent of an area never change; an
  area being retired cannot be edited; an area with sub-areas cannot be retired; an area leaves the tree
  only after it was marked as retiring.
  """
  @slug ~r/^[a-z0-9][a-z0-9-]*$/
  @role ~r/^role:[a-z0-9][a-z0-9-]*$/
  @max_depth 5
  @max_id 200
  @editable ~w(owner steward policy description)
  @max_description 1000

  @type areas :: [map()]
  @type error ::
          :invalid_id
          | :id_too_long
          | :reserved_id
          | :duplicate_id
          | :parent_not_found
          | :parent_retiring
          | :too_deep
          | :invalid_owner
          | :invalid_description
          | :not_found
          | :immutable_field
          | :unknown_field
          | :retiring
          | :has_children
          | :not_retiring

  def max_depth, do: @max_depth

  @doc "Adds `area` under its parent (or at the top)."
  @spec create(areas(), [String.t()], map()) :: {:ok, areas()} | {:error, error()}
  def create(areas, reserved, area) do
    id = area["id"]

    with :ok <- check(is_binary(id) and Regex.match?(@slug, id), :invalid_id),
         :ok <- check(short?(id), :id_too_long),
         :ok <- check(id not in reserved, :reserved_id),
         :ok <- check(find(areas, id) == nil, :duplicate_id),
         :ok <- check(role?(area["owner"]), :invalid_owner),
         :ok <- check(is_nil(area["steward"]) or role?(area["steward"]), :invalid_owner),
         :ok <- check(description?(area["description"]), :invalid_description),
         :ok <- parent(areas, area["parent"]) do
      {:ok, areas ++ [Map.delete(area, "status")]}
    end
  end

  @doc "Whether the areas a network is born with may be made: none with an id over the length of a new one."
  @spec new_ids(areas()) :: :ok | {:error, :id_too_long}
  def new_ids(areas), do: check(Enum.all?(areas, &short?(&1["id"])), :id_too_long)

  @doc "Changes owner, steward, policy or description of an area; never its id, parent or status."
  @spec update(areas(), String.t(), map()) :: {:ok, areas()} | {:error, error()}
  def update(areas, id, changes) do
    with %{} = area <- find(areas, id) || {:error, :not_found},
         :ok <- check(area["status"] != "retiring", :retiring),
         :ok <- fields(changes),
         :ok <- check(description?(changes["description"]), :invalid_description),
         :ok <- check(Enum.all?(changes, &valid_change?/1), :invalid_owner) do
      {:ok, replace(areas, id, Map.merge(area, changes))}
    end
  end

  @doc "Marks an area as being retired: it must not have sub-areas."
  @spec begin_retirement(areas(), String.t()) :: {:ok, areas()} | {:error, error()}
  def begin_retirement(areas, id) do
    with %{} = area <- find(areas, id) || {:error, :not_found},
         :ok <- check(area["status"] != "retiring", :retiring),
         :ok <- check(children(areas, id) == [], :has_children) do
      {:ok,
       replace(
         areas,
         id,
         area |> Map.delete("retirementRejection") |> Map.put("status", "retiring")
       )}
    end
  end

  @doc "The retirement was refused: the area is active again."
  @spec reopen(areas(), String.t()) :: {:ok, areas()} | {:error, error()}
  def reopen(areas, id) do
    with %{} = area <- find(areas, id) || {:error, :not_found},
         :ok <- check(area["status"] == "retiring", :not_retiring) do
      {:ok, replace(areas, id, Map.delete(area, "status"))}
    end
  end

  @doc "The core refused the retirement: the area is active again and keeps what blocked it (counts only)."
  @spec reject_retirement(areas(), String.t(), map()) :: {:ok, areas()} | {:error, error()}
  def reject_retirement(areas, id, counts) do
    with %{} = area <- find(areas, id) || {:error, :not_found},
         :ok <- check(area["status"] == "retiring", :not_retiring) do
      {:ok,
       replace(areas, id, area |> Map.delete("status") |> Map.put("retirementRejection", counts))}
    end
  end

  @doc "The retirement was confirmed: the area leaves the tree."
  @spec remove(areas(), String.t()) :: {:ok, areas()} | {:error, error()}
  def remove(areas, id) do
    with %{} = area <- find(areas, id) || {:error, :not_found},
         :ok <- check(area["status"] == "retiring", :not_retiring),
         :ok <- check(children(areas, id) == [], :has_children) do
      {:ok, Enum.reject(areas, &(&1["id"] == id))}
    end
  end

  @doc "How deep an area is: a top-level area is 1."
  def depth(areas, id), do: depth(areas, id, 0)

  defp depth(_areas, nil, acc), do: acc
  defp depth(areas, id, acc) when acc > 50, do: acc + length(areas) + (id && 0)
  defp depth(areas, id, acc), do: depth(areas, (find(areas, id) || %{})["parent"], acc + 1)

  defp parent(_areas, nil), do: :ok

  defp parent(areas, parent_id) do
    case find(areas, parent_id) do
      nil -> {:error, :parent_not_found}
      %{"status" => "retiring"} -> {:error, :parent_retiring}
      _ -> check(depth(areas, parent_id) < @max_depth, :too_deep)
    end
  end

  defp fields(changes) do
    keys = Map.keys(changes)

    cond do
      Enum.any?(keys, &(&1 in ~w(id parent status))) -> {:error, :immutable_field}
      Enum.all?(keys, &(&1 in @editable)) -> :ok
      true -> {:error, :unknown_field}
    end
  end

  defp valid_change?({"owner", owner}), do: role?(owner)
  defp valid_change?({"steward", steward}), do: is_nil(steward) or role?(steward)
  defp valid_change?({"policy", %{}}), do: true
  defp valid_change?({"description", _}), do: true
  defp valid_change?(_), do: false

  defp find(areas, id), do: Enum.find(areas, &(&1["id"] == id))
  defp children(areas, id), do: Enum.filter(areas, &(&1["parent"] == id))

  defp replace(areas, id, area), do: Enum.map(areas, &if(&1["id"] == id, do: area, else: &1))

  defp description?(nil), do: true

  defp description?(value),
    do: is_binary(value) and String.length(value) <= @max_description

  defp role?(value), do: is_binary(value) and Regex.match?(@role, value)
  # a slug is ASCII: its bytes are its characters
  defp short?(id), do: not is_binary(id) or byte_size(id) <= @max_id

  defp check(true, _error), do: :ok
  defp check(false, error), do: {:error, error}
end
