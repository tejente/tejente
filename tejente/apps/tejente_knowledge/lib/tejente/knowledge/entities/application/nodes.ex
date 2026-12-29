defmodule Tejente.Knowledge.Entities.Application.Nodes do
  @moduledoc false
  # How the rest of `knowledge` meets entities (SPRINT-022), always by comparing folded words, never by a model:
  #
  #  * `for_node/3`: an external node `kind:id` of `link` is an entity when `kind` is the name of its type and
  #    `id` is its external identifier or one of its aliases;
  #  * `named_in/3`: the entities a question names, by name, alias or external identifier.
  #
  # Both read the names index (`EntityStore.find_by_names/2`), one indexed query, and answer only what the actor
  # sees: an entity of an area that is hidden from them does not exist.
  alias Tejente.Knowledge.Entities.Application.Targets
  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityType}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  # a word shorter than this is not a name a question can be said to mention
  @min_key 3
  @max_words 40
  @max_phrase 10
  @shown 3

  @doc "`{:one, entity}`, `{:many, [entity]}` or `:none` for the node `kind:id`."
  def for_node(%Deps{} = d, actor, node) do
    with [kind, id] <- String.split(node, ":", parts: 2),
         key when key != "" <- Entity.fold(id) do
      d.entities.find_by_names(d.scope, [key])
      |> Enum.filter(fn e ->
        EntityType.key(e.type) == EntityType.key(kind) and called?(e, key) and
          Context.can_see_area?(d, actor, e.area)
      end)
      |> case do
        [] -> :none
        [one] -> {:one, one}
        many -> {:many, many}
      end
    else
      _ -> :none
    end
  end

  # the external identifier or an alias: its name alone does not make a node of it
  defp called?(entity, key) do
    key in Enum.map(entity.aliases, &Entity.fold/1) or
      (entity.external_id != nil and Entity.fold(entity.external_id) == key)
  end

  @doc """
  The entities the question names, at most 3, the longest name first: `%{id, name, type, area, linked}` where
  `linked` counts what hangs on each that the actor sees (claims, works, gaps).
  """
  def named_in(%Deps{} = d, actor, question) do
    entities = named(d, actor, question)
    linked = Targets.counts(d, actor, Enum.map(entities, & &1.id))

    for e <- entities do
      %{id: e.id, name: e.name, type: e.type, area: e.area, linked: linked[e.id]}
    end
  end

  @doc "The entities of `named_in/3` themselves, with nothing counted on them (one query)."
  def named(%Deps{} = d, actor, question) do
    phrases = phrases(question)

    case phrases do
      [] ->
        []

      _ ->
        d.entities.find_by_names(d.scope, Map.keys(phrases))
        |> Enum.filter(&Context.can_see_area?(d, actor, &1.area))
        |> Enum.map(&{longest(&1, phrases), &1})
        |> Enum.sort_by(fn {len, e} -> {-len, Entity.fold(e.name), e.id} end)
        |> Enum.take(@shown)
        |> Enum.map(&elem(&1, 1))
    end
  end

  # the folded runs of 1 to 10 consecutive words of the question (at most the first 40), as a map for lookups
  defp phrases(question) do
    words = question |> Entity.fold() |> String.split(" ", trim: true) |> Enum.take(@max_words)

    for size <- 1..@max_phrase,
        run <- Enum.chunk_every(words, size, 1, :discard),
        phrase = Enum.join(run, " "),
        String.length(phrase) >= @min_key,
        into: %{},
        do: {phrase, size}
  end

  defp longest(entity, phrases),
    do:
      entity
      |> Entity.names()
      |> Enum.filter(&Map.has_key?(phrases, &1))
      |> Enum.map(&String.length/1)
      |> Enum.max()
end
