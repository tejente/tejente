defmodule Tejente.Knowledge.Pointers.Application.Search do
  @moduledoc """
  pointer search (PT9, PT10): the pointers the actor knows of, by name, by the words of the description, by area and
  by state and health, in pages.

  `cmd`: `area` or `areas`, `state` (`proposed`, `active`, `retired` or `rejected`), `health` (`ok`, `broken` or `stale`: only active ones have it), `name` (every word is in the
  name), `text` (every word is in the name or the description), `limit` (1–100, default 20) and `cursor`. Words are
  compared ignoring case, accents and punctuation.

  Returns `{:ok, %{pointers, total, next_cursor}}`: `total` counts everything that matches, `next_cursor` is there
  while there is more; the cursor holds the sort key of the last pointer shown, so none repeats or hides. A pointer
  nobody has approved is found only by its author and by who can approve; one whose area or destination the actor
  does not see is never found, and an area they cannot see is `area_not_found`, as for one that does not exist.
  A pointer comes with no instructions: `get` has them.

  The pointers are read as light rows (`PointerRow`), the area of their destinations in one read, and only
  those of the page are loaded whole (PF34, PF36).
  """
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Pointers.Application.Support
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default 20
  @max 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> search(d, actor_id, cmd) end) end)

  defp search(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = Page.limit!(cmd[:limit], @default, @max)
    areas = areas!(d, actor, List.wrap(cmd[:areas]) ++ List.wrap(cmd[:area]))
    from = Page.cursor!(:pointer, cmd[:cursor], &is_tuple/1)
    state = state!(cmd[:state])
    health = health!(cmd[:health])
    name = words(cmd[:name])
    text = words(cmd[:text])

    rows = d.pointers.list_rows(d.scope, %{areas: areas, states: state && [state]})
    destinations = rows |> Enum.map(& &1.destination) |> Enum.reject(&is_nil/1) |> Enum.uniq()
    at = d.entities.areas_of(d.scope, destinations)

    wanted? =
      &(Support.visible_at?(d, actor, &1, at[&1.destination]) and words_in?(&1.name, name) and
          words_in?(&1.name <> " " <> &1.description, text) and
          (is_nil(health) or Support.health(d, &1) == health))

    matching = rows |> Enum.filter(wanted?) |> Enum.sort_by(&key/1)

    page = Enum.filter(matching, &(is_nil(from) or key(&1) > from))
    {shown, more} = Enum.split(page, limit)

    %{
      pointers: d |> load(shown, areas, state, wanted?) |> Enum.map(&Support.summary(d, &1)),
      total: length(matching),
      next_cursor: if(more != [], do: Page.encode(:pointer, key(List.last(shown))))
    }
  end

  # Only the pointers of the page are loaded whole. One that changed since its row was read is shown only if
  # it still matches, so nobody is shown what it became and may not see; the page is then shorter.
  defp load(d, shown, areas, state, wanted?) do
    ids = Enum.map(shown, & &1.id)
    whole = Map.new(d.pointers.get_many(d.scope, ids), &{&1.id, &1})

    for id <- ids,
        pointer = whole[id],
        (pointer && pointer.area in areas) and (is_nil(state) or pointer.state == state),
        wanted?.(pointer),
        do: pointer
  end

  defp state!(nil), do: nil

  defp state!(state) do
    if state in Pointer.states(),
      do: state,
      else:
        Context.fail!(
          :invalid_input,
          "state is #{Enum.join(Pointer.states(), ", ")}"
        )
  end

  defp health!(nil), do: nil
  defp health!(health) when health in [:ok, :broken, :stale], do: health
  defp health!(_), do: Context.fail!(:invalid_input, "health is ok, broken or stale")

  defp areas!(d, actor, wanted) do
    visible = for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id

    for a <- wanted,
        a not in visible,
        do: Context.fail!(:area_not_found, "Area #{a} not found")

    if wanted == [], do: visible, else: Enum.filter(visible, &(&1 in wanted))
  end

  defp words(nil), do: []
  defp words(text), do: text |> Entity.fold() |> String.split(" ", trim: true)

  defp words_in?(_haystack, []), do: true

  defp words_in?(haystack, words) do
    folded = Entity.fold(haystack)
    Enum.all?(words, &String.contains?(folded, &1))
  end

  defp key(%{name: name, id: id}), do: {Entity.fold(name), id}
end
