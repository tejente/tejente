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
  """
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Pointers.Application.Support
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default 20
  @max 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> search(d, actor_id, cmd) end)

  defp search(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = limit!(cmd[:limit])
    areas = areas!(d, actor, List.wrap(cmd[:areas]) ++ List.wrap(cmd[:area]))
    from = cursor!(cmd[:cursor])
    state = state!(cmd[:state])
    health = health!(cmd[:health])
    name = words(cmd[:name])
    text = words(cmd[:text])

    matching =
      d.pointers.list(d.scope, %{areas: areas, states: state && [state]})
      |> Enum.filter(
        &(Support.visible?(d, actor, &1, d.scope) and words_in?(&1.name, name) and
            words_in?(&1.name <> " " <> &1.description, text) and
            (is_nil(health) or Support.health(d, &1) == health))
      )
      |> Enum.sort_by(&key/1)

    page = Enum.filter(matching, &(is_nil(from) or key(&1) > from))
    {shown, more} = Enum.split(page, limit)

    %{
      pointers: Enum.map(shown, &Support.summary(d, &1)),
      total: length(matching),
      next_cursor: if(more != [], do: encode(key(List.last(shown))))
    }
  end

  defp limit!(nil), do: @default
  defp limit!(n) when is_integer(n) and n >= 1 and n <= @max, do: n
  defp limit!(_), do: Context.fail!(:invalid_input, "limit must be between 1 and #{@max}")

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

  defp key(%Pointer{name: name, id: id}), do: {Entity.fold(name), id}

  defp encode(key), do: Base.url_encode64(:erlang.term_to_binary({:pointer, key}), padding: false)

  defp cursor!(nil), do: nil

  defp cursor!(cursor) do
    with true <- is_binary(cursor),
         {:ok, bin} <- Base.url_decode64(cursor, padding: false),
         {:pointer, key} when is_tuple(key) <- safe_term(bin) do
      key
    else
      _ -> Context.fail!(:invalid_cursor, "Unknown cursor: start again without one")
    end
  end

  defp safe_term(bin) do
    :erlang.binary_to_term(bin, [:safe])
  rescue
    ArgumentError -> :error
  end
end
