defmodule Tejente.Knowledge.Entities.Application.DeclareType do
  @moduledoc """
  entity types declare (EN1): the owner of the area says which kinds of entity exist in it. `cmd`:
  `request_id`, `area`, `name`, `kind` (`generic`, `system`, `person`, `document`) and `description`. Whoever
  only writes in the area is refused, with the error that says declaring belongs to the owner. A name is
  unique in the area ignoring case; types are not inherited by sub-areas.
  Returns `{:ok, %{area, name, kind}}`; repeating the `request_id` answers the same.
  """
  alias Tejente.Knowledge.Entities.Application.Support
  alias Tejente.Knowledge.Entities.Domain.EntityType
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> declare(d, actor_id, cmd) end)

  defp declare(d, actor_id, cmd) do
    key = Context.idempotency_key("entity_type_declare", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> declare_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp declare_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    area = Support.area!(d, actor, cmd[:area])
    :ok = Context.writable_area!(d, area)
    :ok = Support.require_owner!(d, actor, area.id)
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      type =
        Context.ok!(
          EntityType.declare(%{
            area: area.id,
            name: cmd[:name],
            kind: cmd[:kind],
            description: cmd[:description],
            by: actor.id,
            at: Context.now(d)
          })
        )

      if d.entities.get_type(tx, area.id, type.name),
        do:
          Context.fail!(
            :type_exists,
            ~s(Type "#{type.name}" is already declared in area #{area.id})
          )

      :ok = d.entities.save_type(tx, type)

      Context.emit(
        ctx,
        tx,
        "EntityTypeDeclared",
        "entity_type:#{area.id}/#{EntityType.key(type.name)}",
        area.id,
        %{name: type.name, kind: type.kind}
      )

      result = %{area: area.id, name: type.name, kind: type.kind}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end
end
