defmodule Tejente.Knowledge.Pending.Domain.Board do
  @moduledoc """
  What `pending` does with the items of every source (PN3, PN5, PN6). Pure.

  The order is total: what blocks others (oldest first), what expires (soonest first), the rest (oldest
  first). A cursor is the sort key of the last item of a page, so items closed between two pages neither
  repeat nor hide any.
  """
  alias Tejente.Knowledge.Pending.Domain.Item

  @urgencies [:blocks, :expires, :normal]

  @doc "The items without those another one covers."
  @spec merge([Item.t()]) :: [Item.t()]
  def merge(items) do
    covered = items |> Enum.flat_map(& &1.covers) |> MapSet.new()
    Enum.reject(items, &MapSet.member?(covered, {&1.type, &1.id}))
  end

  @doc """
  The items of the given types (nil or `[]` = all) and area (nil = all). With `works` (a set of work ids,
  those of one phase, PN27), only the `work` items of those works: no other item has a phase.
  """
  def filter(items, types, area, works \\ nil) do
    Enum.filter(
      items,
      &((types in [nil, []] or &1.type in types) and (is_nil(area) or &1.area == area) and
          (is_nil(works) or (&1.type == :work and MapSet.member?(works, &1.id))))
    )
  end

  def sort(items), do: Enum.sort_by(items, &key/1)

  @doc "The sort key of an item: urgency, the date that counts for it and its id."
  def key(%Item{urgency: :expires} = i), do: {1, stamp(i.expires_at), i.id}
  def key(%Item{urgency: :blocks} = i), do: {0, stamp(i.since), i.id}
  def key(%Item{} = i), do: {2, stamp(i.since), i.id}

  # Sorts after any real instant: what has no date goes last, and keeps its place between two calls.
  defp stamp(nil), do: 9_999_999_999_999_999
  defp stamp(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)

  @doc "`{page, key to resume from or nil}` of items already sorted, after the key `from`."
  def page(sorted, from, limit) do
    rest = if from, do: Enum.drop_while(sorted, &(key(&1) <= from)), else: sorted
    {shown, more} = Enum.split(rest, limit)
    {shown, if(more != [], do: shown |> List.last() |> key())}
  end

  @doc "Exact counts of `items`: overall, by type (every one of `types`) and by urgency."
  def totals(items, types) do
    zero = Map.new(types, &{&1, 0})

    %{
      total: length(items),
      by_type: Map.merge(zero, Enum.frequencies_by(items, & &1.type)),
      by_urgency:
        Map.merge(Map.new(@urgencies, &{&1, 0}), Enum.frequencies_by(items, & &1.urgency))
    }
  end

  @doc """
  Per type with something pending, in the order of `types`: how many, the oldest and the one that lapses
  first (nil when none of the type lapses). Its size depends on the number of types, never on the items.
  """
  def digest(items, types) do
    by_type = Enum.group_by(items, & &1.type)

    for type <- types, group = by_type[type] do
      %{
        type: type,
        total: length(group),
        oldest: Enum.min_by(group, &{stamp(&1.since), &1.id}),
        next_expiry:
          group
          |> Enum.filter(& &1.expires_at)
          |> Enum.min_by(&{stamp(&1.expires_at), &1.id}, fn -> nil end)
      }
    end
  end

  @doc "The page in groups of the same urgency and type, in the order the first of each appears."
  def group(page) do
    marked = Enum.group_by(page, &{&1.urgency, &1.type})

    for {urgency, type} = mark <- page |> Enum.map(&{&1.urgency, &1.type}) |> Enum.uniq(),
        do: %{type: type, urgency: urgency, items: marked[mark]}
  end
end
