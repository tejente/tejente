defmodule Tejente.Knowledge.Entities.Application.Merge do
  @moduledoc """
  entity merge (SPRINT-022): two entities that are the same thing become one. `cmd`: `request_id`, `from` (the
  one that is absorbed), `into` (the one that survives) and `reason` (required). `opts`: `admin`, whether the
  caller administers the network, and `trust`, whether it holds `knowledge.entity.trust` (the edge tells both;
  this never decides them). Without `trust` a merge that would lose the address of a system is refused (EN34).

  Only the owner of the area or an administrator of the network merges: an id stops existing as an entity.
  Both must be of the same area and type; their external identifiers must not differ (if only one has it, it
  is kept). The survivor gains the aliases of the absorbed one (and its name as an alias), the union of both
  sets of links without repeats, and a history that carries both and cites the merge (with no count of links:
  `links_added` of the answer counts only those the merger sees). The absorbed one stays
  as a redirection: asking for its id answers the survivor. There is no split: it cannot be undone.

  Returns `{:ok, %{entity_id, absorbed, aliases_added, links_added}}`; repeating the `request_id` answers the
  same and merges nothing. The event `EntityMerged` carries ids and counts, never the text of a claim.
  """
  alias Tejente.Knowledge.Entities.Application.{Support, Targets}
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> merge(d, actor_id, cmd, opts) end)

  defp merge(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("entity_merge", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> merge_new(d, actor_id, cmd, key, opts)
      previous -> previous
    end
  end

  defp merge_new(d, actor_id, cmd, key, opts) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    into = Support.visible!(d, actor, cmd[:into], d.scope)
    from = Support.visible!(d, actor, cmd[:from], d.scope)
    area = Context.must_area(d, into.area)
    :ok = Context.writable_area!(d, area)
    :ok = authorize!(d, actor, area.id, opts)
    :ok = Support.forbidden!(d, area, [cmd[:reason]])
    ctx = Context.new(d, actor)

    d.uow.in_areas(d.scope, Enum.uniq([into.area, from.area]), fn tx ->
      into = Support.visible!(d, actor, into.id, tx)
      from = Support.visible!(d, actor, from.id, tx)
      held = d.entities.links(tx, into.id)
      added = Enum.reject(d.entities.links(tx, from.id), &(&1 in held))

      {survivor, absorbed} =
        Context.ok!(
          Entity.merge(into, from, %{
            by: actor.id,
            at: Context.now(d),
            reason: cmd[:reason],
            trust: opts[:trust] == true
          })
        )

      # the absorbed one lets go of its identifier first: it is unique per area and type
      :ok = d.entities.save(tx, absorbed)
      :ok = d.entities.remove_links(tx, from.id)
      :ok = move_pointer_links(d, tx, from.id, into.id)

      for %{type: type, target_id: target} <- added,
          do: d.entities.add_link(tx, into.id, type, target)

      :ok = d.entities.save(tx, survivor)

      aliases_added = survivor.aliases -- into.aliases

      Context.emit(ctx, tx, "EntityMerged", "entity:#{into.id}", area.id, %{
        into: into.id,
        absorbed: from.id,
        aliases_added: length(aliases_added)
      })

      result = %{
        entity_id: into.id,
        absorbed: from.id,
        aliases_added: aliases_added,
        links_added: Enum.count(added, &visible?(d, actor, &1))
      }

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  # What the absorbed one used goes to the survivor; where both used the same pointer, the survivor's note stays.
  defp move_pointer_links(d, tx, from, into) do
    held = for l <- d.pointers.links_from(tx, :entity, [into]), do: l.pointer_id

    for link <- d.pointers.links_from(tx, :entity, [from]) do
      :ok = d.pointers.delete_link(tx, link.pointer_id, :entity, from)

      if link.pointer_id not in held,
        do: :ok = d.pointers.put_link(tx, %{link | from_id: into})
    end

    :ok
  end

  # The merger is told only of the links it sees: a count of what it may not see would tell that it exists.
  defp visible?(d, actor, %{type: type, target_id: id}),
    do: match?({:ok, _}, Targets.fetch(d, actor, type, id))

  defp authorize!(d, actor, area, opts) do
    if opts[:admin] == true or Support.owner?(d, actor, area),
      do: :ok,
      else:
        Context.fail!(
          :forbidden,
          "Only the owner of area #{area} or an administrator of the network merges entities; ask them"
        )
  end
end
