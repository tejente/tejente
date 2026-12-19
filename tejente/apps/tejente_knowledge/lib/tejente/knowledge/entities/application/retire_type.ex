defmodule Tejente.Knowledge.Entities.Application.RetireType do
  @moduledoc """
  entity types retire (EN1): the owner of the area takes a type away. A type with entities is not retired
  (`type_in_use`, with how many): the entities are moved to another type or the type stays. `cmd`:
  `request_id`, `area` and `name`. Returns `{:ok, %{area, name}}`; repeating the `request_id` answers the same.
  """
  alias Tejente.Knowledge.Entities.Application.Support
  alias Tejente.Knowledge.Entities.Domain.EntityType
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> retire(d, actor_id, cmd) end)

  defp retire(d, actor_id, cmd) do
    key = Context.idempotency_key("entity_type_retire", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> retire_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp retire_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    area = Support.area!(d, actor, cmd[:area])
    :ok = Context.writable_area!(d, area)
    :ok = Support.require_owner!(d, actor, area.id)
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      type = Support.type!(d, area.id, cmd[:name], tx)
      count = d.entities.count_of_type(tx, area.id, type.name)

      if count > 0,
        do:
          Context.fail!(
            :type_in_use,
            ~s(Type "#{type.name}" has #{count} entities in area #{area.id}: move them to another type first)
          )

      :ok = d.entities.delete_type(tx, area.id, type.name)

      Context.emit(
        ctx,
        tx,
        "EntityTypeRetired",
        "entity_type:#{area.id}/#{EntityType.key(type.name)}",
        area.id,
        %{name: type.name}
      )

      result = %{area: area.id, name: type.name}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end
end
