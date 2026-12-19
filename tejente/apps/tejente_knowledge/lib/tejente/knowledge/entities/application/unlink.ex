defmodule Tejente.Knowledge.Entities.Application.Unlink do
  @moduledoc """
  entity unlink (SPRINT-022): take a claim, a work or a gap off an entity. `cmd`: `request_id`, `id` (the
  entity) and `target`. The same rules as `Link`: the area of the entity is seen, the target is seen (a hidden
  one is `not_found` and nobody learns it was linked). Taking off what is not there is not an error:
  `removed: false`. Returns `{:ok, %{entity_id, type, target, removed}}`.
  """
  alias Tejente.Knowledge.Entities.Application.{Link, Support}
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> unlink(d, actor_id, cmd) end)

  defp unlink(d, actor_id, cmd) do
    key = Context.idempotency_key("entity_unlink", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> unlink_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp unlink_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.live!(Support.visible!(d, actor, cmd[:id], d.scope))
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :write)
    %{type: type, target_id: target} = Link.target!(d, actor, cmd[:target])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      entity = Support.live!(Support.visible!(d, actor, seen.id, tx))
      removed? = d.entities.remove_link(tx, entity.id, type, target) == :removed

      if removed? do
        by = %{by: actor.id, at: Context.now(d)}

        :ok =
          d.entities.save(tx, Entity.record(entity, :unlinked, %{type: type, target: target}, by))

        Context.emit(ctx, tx, "EntityUnlinked", "entity:#{entity.id}", area.id, %{
          type: type,
          target: target
        })
      end

      result = %{entity_id: entity.id, type: type, target: target, removed: removed?}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end
end
