defmodule Tejente.Knowledge.Entities.Application.Search do
  @moduledoc """
  entity search (EN8, EN9): the entities of the areas the actor sees, by name, in pages.

  `cmd`: `area` or `areas`, `type`, `name` (exact: the name or any alias is called that), `alias` (exact, an
  alias), `external_id` (exact), `text` (every word, in the name, the aliases or the external identifier),
  `limit` (1–100, default 20) and `cursor`. Names are compared ignoring case, accents and punctuation; the
  external identifier is exact.

  Returns `{:ok, %{entities, total, next_cursor}}`: `total` counts everything that matches, `next_cursor` is
  there while there is more. The cursor holds the sort key of the last entity shown, so entities created or
  changed between two pages do not repeat or hide any. An area the actor cannot see is `area_not_found`, the
  same answer as for one that does not exist, and none of its entities ever comes out.
  """
  alias Tejente.Knowledge.Entities.Application.Support
  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityType}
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
    from = Page.cursor!(:entity, cmd[:cursor], &is_tuple/1)
    filters = filters(cmd)

    matching =
      d.entities.list(d.scope, %{areas: areas})
      |> Enum.reject(&Entity.merged?/1)
      |> Enum.filter(&matches?(&1, filters))
      |> Enum.sort_by(&key/1)

    page = Enum.filter(matching, &(is_nil(from) or key(&1) > from))
    {shown, more} = Enum.split(page, limit)

    %{
      entities: Enum.map(shown, &Support.view/1),
      total: length(matching),
      next_cursor: if(more != [], do: Page.encode(:entity, key(List.last(shown))))
    }
  end

  defp areas!(d, actor, wanted) do
    visible = for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id

    for a <- wanted,
        a not in visible,
        do: Context.fail!(:area_not_found, "Area #{a} not found")

    if wanted == [], do: visible, else: Enum.filter(visible, &(&1 in wanted))
  end

  defp filters(cmd) do
    %{
      type: cmd[:type] && EntityType.key(cmd[:type]),
      name: cmd[:name] && Entity.fold(cmd[:name]),
      alias: cmd[:alias] && Entity.fold(cmd[:alias]),
      external_id: cmd[:external_id] && String.trim(cmd[:external_id]),
      words: words(cmd[:text])
    }
  end

  defp matches?(entity, f), do: kind?(entity, f) and called?(entity, f) and words?(entity, f)

  defp kind?(entity, f), do: is_nil(f.type) or EntityType.key(entity.type) == f.type

  defp called?(entity, f) do
    (is_nil(f.name) or Entity.fold(entity.name) == f.name) and
      (is_nil(f.alias) or f.alias in Enum.map(entity.aliases, &Entity.fold/1)) and
      (is_nil(f.external_id) or entity.external_id == f.external_id)
  end

  defp words?(entity, f), do: f.words == [] or Entity.words?(entity, f.words)

  defp words(nil), do: []
  defp words(text), do: text |> Entity.fold() |> String.split(" ", trim: true)

  defp key(%Entity{name: name, id: id}), do: {Entity.fold(name), id}
end
