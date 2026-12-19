defmodule Tejente.Knowledge.Entities.Application.Link do
  @moduledoc """
  entity link (SPRINT-022): hang a claim, a work or a gap on an entity, so the entity's card shows it. `cmd`:
  `request_id`, `id` (the entity) and `target` (a `claim_…`, `work_…` or `gap_…` id). Whoever sees the area of
  the entity may link a target they see themselves; a target that is missing and one the actor cannot see
  answer the same `not_found`. A merged entity is a redirection and takes no links.

  The same link twice is one: the second answers `created: false` and writes nothing. A new link leaves a
  history entry and an `EntityLinked` event, both with ids and no text. Returns
  `{:ok, %{entity_id, type, target, created}}`; repeating the `request_id` answers the same.
  """
  alias Tejente.Knowledge.Entities.Application.{Support, Targets}
  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityLink}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> link(d, actor_id, cmd) end)

  defp link(d, actor_id, cmd) do
    key = Context.idempotency_key("entity_link", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> link_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp link_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.live!(Support.visible!(d, actor, cmd[:id], d.scope))
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :write)
    %{type: type, target_id: target} = target!(d, actor, cmd[:target])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      entity = Support.live!(Support.visible!(d, actor, seen.id, tx))
      created? = d.entities.add_link(tx, entity.id, type, target) == :added

      if created? do
        by = %{by: actor.id, at: Context.now(d)}

        :ok =
          d.entities.save(tx, Entity.record(entity, :linked, %{type: type, target: target}, by))

        Context.emit(ctx, tx, "EntityLinked", "entity:#{entity.id}", area.id, %{
          type: type,
          target: target
        })
      end

      result = %{entity_id: entity.id, type: type, target: target, created: created?}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  @doc false
  # The link to `id`, when it names a claim, a work or a gap the actor sees; the same refusal for a hidden target.
  def target!(%Deps{} = d, actor, id) do
    case EntityLink.build(id) do
      {:ok, %{type: type, target_id: target} = link} ->
        case Targets.fetch(d, actor, type, target) do
          {:ok, _target} -> link
          :error -> Context.fail!(:not_found, "#{type} #{target} not found")
        end

      {:error, message} ->
        Context.fail!(:invalid_input, message)
    end
  end
end
