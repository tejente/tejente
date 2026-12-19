defmodule Tejente.Knowledge.Entities.Application.Create do
  @moduledoc """
  entity create (EN2, EN3, EN5, EN7): a new entity of a type the area declared, in an area the actor sees and
  writes in; no approval. `cmd`: `request_id`, `area`, `type`, `name`, `aliases`, `external_id`, `responsible`,
  the fields of the kind of the type (`webhook_url` and `trusted`; `person_kind` and `member_id`;
  `document_kind` and `document_id`) and `reason`. `opts`: `trust`, whether the caller holds
  `knowledge.entity.trust` (needed to set `trusted` or `webhook_url`).

  `name`, `aliases`, `external_id` and the reason go through the forbidden data of the area. The external
  identifier is unique in its area and type. Returns `{:ok, %{entity_id, area, type, name}}`; repeating the
  `request_id` answers the same and creates nothing.

  Like `propose`, it warns instead of refusing: `similar` lists up to 3 entities of the same area and type
  whose name or alias is, deterministically, the same thing as the new one's (no model, no cost; see
  `Entity.similar?/2`), and the new entity is created all the same. With `dry_run: true` nothing is written:
  it answers `{:ok, %{status: :dry_run_ok, similar}}` after checking everything a real call checks.
  """
  alias Tejente.Knowledge.Entities.Application.Support
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> create(d, actor_id, cmd, opts) end)

  defp create(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("entity_create", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> create_new(d, actor_id, cmd, key, opts)
      previous -> previous
    end
  end

  defp create_new(d, actor_id, cmd, key, opts) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    area = Support.area!(d, actor, cmd[:area])
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :write)
    declared = Support.type!(d, area.id, cmd[:type], d.scope)
    fields = Support.class_fields(cmd)

    :ok =
      Support.forbidden!(d, area, [cmd[:name], cmd[:aliases], cmd[:external_id], cmd[:reason]])

    :ok = Support.responsible!(d, cmd[:responsible])
    :ok = Support.targets!(d, actor, fields)
    ctx = Context.new(d, actor)
    similar = Support.similar(d, area.id, declared.name, [cmd[:name] | List.wrap(cmd[:aliases])])

    if cmd[:dry_run] == true,
      do: dry_run(d, actor, area, cmd, fields, similar, opts),
      else: write(d, actor, area, cmd, {fields, similar}, opts, {key, ctx})
  end

  # Everything a real call checks, nothing written: the entity is built and its identifier looked up.
  defp dry_run(d, actor, area, cmd, fields, similar, opts) do
    type = Support.type!(d, area.id, cmd[:type], d.scope)

    entity = Context.ok!(Entity.create(attrs(d, actor, area, type, cmd, fields, opts)))
    :ok = Support.unique!(d, d.scope, area.id, type.name, entity.external_id, entity.id)

    %{status: :dry_run_ok, area: area.id, type: type.name, name: entity.name}
    |> put_similar(similar)
  end

  defp write(d, actor, area, cmd, {fields, similar}, opts, {key, ctx}) do
    d.uow.in_area(d.scope, area.id, fn tx ->
      # the owner may have retired the type while we checked: read it again under the lock
      type = Support.type!(d, area.id, cmd[:type], tx)

      entity = Context.ok!(Entity.create(attrs(d, actor, area, type, cmd, fields, opts)))

      :ok = Support.unique!(d, tx, area.id, type.name, entity.external_id, entity.id)
      :ok = d.entities.save(tx, entity)

      Context.emit(ctx, tx, "EntityCreated", "entity:#{entity.id}", area.id, %{
        name: entity.name,
        type: entity.type
      })

      result =
        put_similar(
          %{entity_id: entity.id, area: area.id, type: entity.type, name: entity.name},
          similar
        )

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp attrs(d, actor, area, type, cmd, fields, opts) do
    Map.merge(fields, %{
      id: Context.next_id(d, "entity"),
      area: area.id,
      type: type.name,
      kind: type.kind,
      name: cmd[:name],
      aliases: cmd[:aliases],
      external_id: cmd[:external_id],
      responsible: cmd[:responsible],
      author: actor.id,
      at: Context.now(d),
      reason: cmd[:reason],
      trust: opts[:trust] == true
    })
  end

  defp put_similar(result, []), do: result
  defp put_similar(result, similar), do: Map.put(result, :similar, similar)
end
