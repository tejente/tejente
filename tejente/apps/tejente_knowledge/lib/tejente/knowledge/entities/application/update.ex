defmodule Tejente.Knowledge.Entities.Application.Update do
  @moduledoc """
  entity update (EN2, EN5, EN6, EN7): change an entity and leave the trace of who, when, what and why.
  Whoever sees the area and writes in it changes an entity, without approval.

  `cmd`: `request_id`, `id` and any of `name`, `aliases` (the whole list), `external_id`, `responsible` (an
  empty text clears them), `type` (another type of the area), `webhook_url`, `trusted`, `person_kind`,
  `member_id`, `document_kind`, `document_id` and `reason`. `opts`: `trust`, whether the caller holds
  `knowledge.entity.trust`: without it `trusted` and `webhook_url` are refused, and so is a type that would
  drop the address (EN34). A new type, a new address or a kind that is not `system` switch `trusted` off.

  Returns `{:ok, %{entity_id, changed}}`; repeating the `request_id` answers the same and changes nothing.
  """
  alias Tejente.Knowledge.Entities.Application.Support
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @fields ~w(name aliases external_id responsible webhook_url trusted person_kind member_id document_kind document_id)a

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> update(d, actor_id, cmd, opts) end)

  defp update(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("entity_update", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> update_new(d, actor_id, cmd, key, opts)
      previous -> previous
    end
  end

  defp update_new(d, actor_id, cmd, key, opts) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.live!(Support.visible!(d, actor, cmd[:id], d.scope))
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :write)
    changes = cmd |> Map.take(@fields) |> Map.reject(fn {_k, v} -> is_nil(v) end)

    :ok =
      Support.forbidden!(d, area, [
        changes[:name],
        changes[:aliases],
        changes[:external_id],
        cmd[:reason]
      ])

    :ok = Support.responsible!(d, changes[:responsible])
    :ok = Support.targets!(d, actor, changes)
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      entity = Support.live!(Support.visible!(d, actor, seen.id, tx))
      changes = with_type(d, tx, area.id, entity, cmd[:type], changes)

      {updated, changed} =
        Context.ok!(
          Entity.edit(entity, changes, %{
            by: actor.id,
            at: Context.now(d),
            reason: cmd[:reason],
            trust: opts[:trust] == true
          })
        )

      if changed != [] do
        :ok = Support.unique!(d, tx, area.id, updated.type, updated.external_id, updated.id)
        :ok = d.entities.save(tx, updated)

        Context.emit(ctx, tx, "EntityUpdated", "entity:#{updated.id}", area.id, %{fields: changed})
      end

      result = %{entity_id: updated.id, changed: changed}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  # Another type of the same area: it must be declared, and its kind decides the fields.
  defp with_type(_d, _tx, _area, _entity, nil, changes), do: changes

  defp with_type(d, tx, area_id, entity, name, changes) do
    type = Support.type!(d, area_id, name, tx)

    if type.name == entity.type,
      do: changes,
      else: Map.merge(changes, %{type: type.name, kind: type.kind})
  end
end
