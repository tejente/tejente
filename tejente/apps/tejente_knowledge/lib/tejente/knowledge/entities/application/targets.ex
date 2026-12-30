defmodule Tejente.Knowledge.Entities.Application.Targets do
  @moduledoc false
  # What hangs on an entity (SPRINT-022): the claims, works and gaps it is linked to, and who may see them.
  # What the reader does not see is not there: not in the list, not in the totals, not as a count.
  alias Tejente.Knowledge.Entities.Domain.EntityLink
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Domain.Work

  @open_gaps [:predicted, :open, :proposed]
  @pointer "Live data: do not answer with this text; read the value in the system it points to."

  @doc "The target of a link, if the actor sees it: `{:ok, target}` or `:error` (missing and hidden alike)."
  def fetch(%Deps{} = d, actor, type, id) do
    case lookup(d, type, id) do
      nil -> :error
      target -> if visible?(d, actor, type, target), do: {:ok, target}, else: :error
    end
  end

  @doc "Whether the actor sees a claim, work or gap that was already read."
  def sees?(%Deps{} = d, actor, type, target), do: visible?(d, actor, type, target)

  defp lookup(d, :claim, id), do: d.claims.get(d.scope, id)
  defp lookup(d, :work, id), do: d.work.get(d.scope, id)
  defp lookup(d, :gap, id), do: d.gaps.get(d.scope, id)

  defp visible?(d, actor, :claim, claim), do: Context.can_see?(d, actor, claim)
  defp visible?(d, actor, :work, work), do: Context.can_see_area?(d, actor, work.area)
  defp visible?(_d, _actor, :gap, %Gap{area: nil}), do: true
  defp visible?(d, actor, :gap, gap), do: Context.can_see_area?(d, actor, gap.area)

  @doc """
  What hangs on the entity that the actor sees and is standing: active claims, open works and open gaps, each
  as `%{total, items}` with at most `limit` items, in the order they were linked.
  """
  def hanging(%Deps{} = d, actor, entity_id, limit),
    do: hanging_of(d, actor, [entity_id], limit)[entity_id]

  # `%{entity_id => what hangs on it}`: the links of each entity and then one read for each kind of target,
  # however many the links.
  defp hanging_of(d, actor, entity_ids, limit) do
    links = Map.new(entity_ids, &{&1, d.entities.links(d.scope, &1)})
    targets = targets(d, links |> Map.values() |> Enum.concat())

    Map.new(links, fn {entity_id, links} ->
      seen =
        for %{type: type, target_id: id} <- links,
            target = targets[{type, id}],
            visible?(d, actor, type, target),
            standing?(type, target),
            do: {type, target}

      {entity_id, by_type(seen, limit)}
    end)
  end

  # `%{{type, id} => target}` of the targets of the links that exist.
  defp targets(d, links) do
    links
    |> Enum.group_by(& &1.type, & &1.target_id)
    |> Enum.flat_map(fn {type, ids} ->
      for target <- lookup_many(d, type, Enum.uniq(ids)), do: {{type, target.id}, target}
    end)
    |> Map.new()
  end

  defp lookup_many(d, :claim, ids), do: d.claims.get_many(d.scope, ids)
  defp lookup_many(d, :work, ids), do: d.work.get_many(d.scope, ids)
  defp lookup_many(d, :gap, ids), do: d.gaps.get_many(d.scope, ids)

  defp by_type(seen, limit) do
    for type <- EntityLink.types(), into: %{} do
      of_type = for {^type, target} <- seen, do: target

      {pluralize(type),
       %{total: length(of_type), items: of_type |> Enum.take(limit) |> Enum.map(&view(type, &1))}}
    end
  end

  defp pluralize(:claim), do: :claims
  defp pluralize(:work), do: :works
  defp pluralize(:gap), do: :gaps

  defp standing?(:claim, claim), do: claim.state == :active
  defp standing?(:work, work), do: Work.open?(work)
  defp standing?(:gap, gap), do: gap.state in @open_gaps

  defp view(:claim, c) do
    base = %{
      id: c.id,
      text: c.text,
      type: c.type,
      area: c.area,
      owner: c.owner,
      valid_until: c.valid_until
    }

    if c.type == :pointer, do: Map.put(base, :instruction, @pointer), else: base
  end

  defp view(:work, w),
    do: Map.take(w, [:id, :title, :state, :priority, :area, :due_at])

  defp view(:gap, g), do: %{id: g.id, question: g.question, state: g.state, area: g.area}

  @doc "The counts of `hanging/4`, without the items, of each of the entities: `%{entity_id => counts}`."
  def counts(%Deps{} = d, actor, entity_ids) do
    for {entity_id, hanging} <- hanging_of(d, actor, entity_ids, 0), into: %{} do
      {entity_id, Map.new(hanging, fn {type, %{total: total}} -> {type, total} end)}
    end
  end
end
