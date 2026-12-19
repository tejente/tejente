defmodule Tejente.Knowledge.Entities.Application.Delete do
  @moduledoc """
  entity delete (SPRINT-023, EN20–EN23): the entity is removed for data protection, with the claims that hang
  only on it, and nothing derived from its text stays. `cmd`: `request_id`, `id` and `reason` (required).
  `opts`: `admin`, whether the caller administers the network (the edge tells it; this never decides it).

  Who: the owner of the area of the entity (or whoever is delegated to approve there) who also sees **every area
  of the claims that go** (nobody destroys what they cannot see), or an administrator of the network. An owner
  who does not see one of them is refused with a message that names no area and counts no claim, and nothing is
  deleted. Anybody else who sees the entity is refused; whoever does not see its area gets `not_found`.

  What goes, in one transaction under the lock of every area it touches (the area of the entity and those of
  its exclusive claims, sorted, so it never waits in a different order than another call):

  - the entity, the redirections of the entities that were merged into it and what hung on them;
  - the claims that hang **only** on this entity, whatever their state and area, with everything the network
    derived from them (see `EntityPurge`: events, history, vector and lexical indexes, cache of questions and
    verdicts, uses, pending notices, results of earlier requests, dependencies, disputes, examples, handoffs);
  - the claims that hang on other entities too are **unlinked**, not deleted; so are the works and the gaps
    (they stay, with their own text, and a work loses its link to a deleted claim; a gap whose proposal was a
    deleted claim is reopened);
  - every pointer whose destination it is (or a redirection of it) is retired and emptied, `contact` included
    (`DestinationPurger`, ADR-064): its links and vector go and it stays as a tombstone with no data;
  - what the network captured by itself that names the entity (its name, aliases or identifier, as words): the
    questions that were asked (the use log) and the gaps a search predicted, with their events. What a person
    wrote in a work or in a gap they declared or reported is theirs: it stays, unlinked.

  What stays is a tombstone with no data (`EntityTombstone`): id, type, area, who, when, why and counts. The
  documents of custody and the vault are not touched, and no external call is made: the claims lose their
  links to fragments of documents, and that is all the vault sees of this.

  Returns `{:ok, %{entity_id, status: :deleted, deleted, unlinked, tombstone}}` where `deleted` and `unlinked`
  list ids by kind (`deleted` has `entity`, `redirections`, `claims` and the predicted `gaps`). Repeating the `request_id` answers the same and deletes nothing; deleting what is already
  deleted is `gone` (the tombstone) and not an error of the system.
  """
  alias Tejente.Knowledge.Entities.Application.Support
  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityTombstone}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @attempts 3

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> delete(d, actor_id, cmd, opts) end)

  defp delete(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("entity_delete", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> delete_new(d, actor_id, cmd, key, opts)
      previous -> previous
    end
  end

  defp delete_new(d, actor_id, cmd, key, opts) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.live!(Support.visible!(d, actor, cmd[:id], d.scope))
    area = Context.must_area(d, seen.area)
    :ok = authorize!(d, actor, area.id, opts)
    reason = reason!(cmd[:reason])
    :ok = Support.forbidden!(d, area, [reason])
    ctx = Context.new(d, actor)
    locked_run(d, {actor, ctx, seen.id, reason, key, opts}, @attempts)
  end

  defp locked_run(_d, _args, 0),
    do:
      Context.fail!(
        :conflict,
        "The claims of this entity changed while it was being deleted: try again"
      )

  defp locked_run(d, {actor, ctx, id, reason, key, opts} = args, attempts) do
    areas = plan(d, id, d.scope).areas

    result =
      d.uow.in_areas(d.scope, areas, fn tx ->
        plan = plan(d, id, tx)
        :ok = sees_all!(d, actor, plan, opts)

        if plan.areas -- areas == [],
          do: apply_plan(d, {actor, ctx, reason, key}, plan, tx),
          else: :retry
      end)

    if result == :retry, do: locked_run(d, args, attempts - 1), else: result
  end

  # What the deletion touches, read under the locks it holds: the entity and the redirections of the ones
  # merged into it, its links, and the claims that hang on no other entity.
  defp plan(d, id, reader) do
    entity =
      Support.live!(
        d.entities.get(reader, id) || Context.fail!(:not_found, "Entity #{id} not found")
      )

    redirections = redirections(d, reader, entity)
    links = d.entities.links(reader, entity.id)

    claim_ids = for %{type: :claim, target_id: target} <- links, do: target

    {exclusive, shared} =
      Enum.split_with(claim_ids, fn claim ->
        d.entities.entities_of(reader, :claim, claim) == [entity.id]
      end)

    exclusive_claims = d.claims.get_many(reader, exclusive)
    destroyed = Enum.uniq([entity.area | Enum.map(exclusive_claims, & &1.area)])

    aimed =
      d.destinations.areas(d, reader, [entity.id | Enum.map(redirections, & &1.id)])

    %{
      entity: entity,
      redirections: redirections,
      exclusive: exclusive_claims,
      shared: shared,
      works: for(%{type: :work, target_id: target} <- links, do: target),
      gaps: for(%{type: :gap, target_id: target} <- links, do: target),
      # what the actor has to see, and what has to be locked: the areas of the pointers only the second, since
      # they are retired whoever deletes and a refusal would tell of a pointer that is hidden (PT9)
      destroyed: destroyed,
      areas: Enum.uniq(Enum.sort(destroyed ++ aimed))
    }
  end

  # Entities merged into this one, and into those: they hold its old names.
  defp redirections(d, reader, entity), do: collect(d, reader, entity, [entity.id], [])

  defp collect(d, reader, entity, frontier, found) do
    next =
      d.entities.list(reader, %{areas: [entity.area], type: entity.type})
      |> Enum.filter(
        &(Entity.merged?(&1) and &1.merged_into in frontier and
            &1.id not in Enum.map(found, fn e -> e.id end))
      )

    if next == [],
      do: found,
      else: collect(d, reader, entity, Enum.map(next, & &1.id), found ++ next)
  end

  defp apply_plan(d, {actor, ctx, reason, key}, plan, tx) do
    entity = plan.entity
    claim_ids = Enum.map(plan.exclusive, & &1.id)
    now = Context.now(d)

    :ok = reopen_gaps(d, tx, claim_ids)
    :ok = calm_disputes(d, tx, plan.exclusive)

    texts =
      Enum.flat_map(plan.exclusive, fn claim ->
        [claim.text, claim.source && claim.source[:excerpt]]
      end)

    entity_ids = [entity.id | Enum.map(plan.redirections, & &1.id)]
    names = entity_names([entity | plan.redirections])

    # What points at the entity is retired and emptied first; the purge then cleans what names it (SPRINT-027).
    aimed = d.destinations.purge(d, tx, %{entities: entity_ids, by: actor.id, at: now})

    %{gaps: predicted} =
      d.purge.purge(tx, %{
        entities: entity_ids,
        claims: claim_ids,
        texts: texts,
        names: names,
        pointers: Enum.map(aimed.pointers, & &1.id),
        revisions: aimed.revisions
      })

    for id <- entity_ids, do: :ok = d.entities.delete(tx, id)

    deleted = %{
      entity: entity.id,
      redirections: Enum.map(plan.redirections, & &1.id),
      claims: claim_ids,
      gaps: predicted
    }

    unlinked = %{claims: plan.shared, works: plan.works, gaps: plan.gaps -- predicted}

    tombstone =
      EntityTombstone.build(entity, %{
        by: actor.id,
        at: now,
        reason: reason,
        deleted: %{
          redirections: length(plan.redirections),
          claims: length(claim_ids),
          gaps: length(deleted.gaps)
        },
        unlinked: Map.new(unlinked, fn {kind, ids} -> {kind, length(ids)} end)
      })

    :ok = d.entities.save_tombstone(tx, tombstone)

    # after the purge, so that these keep what little they say: ids, no text
    for pointer <- aimed.pointers do
      Context.emit(ctx, tx, "PointerRetired", "pointer:#{pointer.id}", pointer.area, %{
        unlinked: pointer.unlinked
      })
    end

    Context.emit(ctx, tx, "EntityDeleted", "entity:#{entity.id}", entity.area, %{
      type: entity.type,
      reason: reason,
      deleted: tombstone.deleted,
      unlinked: tombstone.unlinked
    })

    result = %{
      entity_id: entity.id,
      status: :deleted,
      deleted: deleted,
      unlinked: unlinked,
      tombstone: EntityTombstone.view(tombstone)
    }

    :ok = d.idempotency.save(tx, key, result)
    result
  end

  # What the entities were called by, as words: what the questions that were asked about them carry.
  defp entity_names(entities) do
    entities
    |> Enum.flat_map(&[&1.name, &1.external_id | &1.aliases])
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&Entity.fold/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  # A gap whose proposed answer was one of these claims asks again, as when a proposal is rejected.
  defp reopen_gaps(d, tx, claim_ids) do
    for claim <- claim_ids,
        gap <- d.gaps.list(tx, %{proposal: claim, states: [:proposed]}) do
      :ok = d.gaps.save(tx, %{gap | state: :open, proposal: nil})
    end

    :ok
  end

  # The other side of an open dispute with a deleted claim goes back to the state it had before it.
  defp calm_disputes(d, tx, claims) do
    ids = Enum.map(claims, & &1.id)

    for claim <- claims,
        dispute <- d.disputes.find_open_involving(tx, claim.id),
        {other_id, previous} <- [other_side(dispute, claim.id)],
        other_id not in ids,
        other = d.claims.get(tx, other_id),
        other != nil and other.state == :disputed and not is_nil(previous),
        [dispute] == d.disputes.find_open_involving(tx, other_id) do
      :ok = d.claims.save(tx, %{other | state: previous})
    end

    :ok
  end

  defp other_side(%{claim: claim, against: against} = dispute, claim),
    do: against && {against, dispute.against_previous_state}

  defp other_side(%{claim: other} = dispute, _claim), do: {other, dispute.previous_state}

  defp reason!(reason) do
    text = reason |> to_string() |> String.trim()

    cond do
      text == "" ->
        Context.fail!(
          :invalid_input,
          "reason is required to delete an entity: say why it is deleted"
        )

      String.length(text) > Entity.max_reason() ->
        Context.fail!(:invalid_input, "reason has at most #{Entity.max_reason()} characters")

      true ->
        text
    end
  end

  # Nobody destroys what they cannot see: unless they administer the network, the actor must see every area of
  # the claims that go. The refusal says nothing of which areas or how many claims (what is hidden is not told).
  defp sees_all!(_d, _actor, _plan, %{admin: true}), do: :ok

  defp sees_all!(d, actor, plan, _opts) do
    if Enum.all?(plan.destroyed, &Context.can_see_area?(d, actor, &1)),
      do: :ok,
      else:
        Context.fail!(
          :forbidden,
          "Part of what hangs on this entity is outside what you can see: only an administrator of the network deletes it"
        )
  end

  defp authorize!(d, actor, area, opts) do
    if opts[:admin] == true or Support.owner?(d, actor, area),
      do: :ok,
      else:
        Context.fail!(
          :forbidden,
          "Only the owner of area #{area} or an administrator of the network deletes entities; ask them"
        )
  end
end
