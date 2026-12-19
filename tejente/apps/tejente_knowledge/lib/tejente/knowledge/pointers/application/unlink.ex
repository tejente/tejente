defmodule Tejente.Knowledge.Pointers.Application.Unlink do
  @moduledoc """
  pointer unlink (PT19): take a claim or an entity off a pointer. `cmd`: `request_id`, `id` (the pointer) and
  `target` (a `claim_…` or `entity_…`). Same rule as `link`: only the owner of the area (or a delegate with
  `approve`); a target that is missing or hidden is `not_found`, and who sees both and may not is `forbidden`. Returns `{:ok, %{pointer_id, target, type, removed}}` (`removed: false`
  when it was not linked); repeating the `request_id` answers the same.
  """
  alias Tejente.Knowledge.Pointers.Application.{Links, Support}
  alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerLink}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> unlink(d, actor_id, cmd) end)

  defp unlink(d, actor_id, cmd) do
    key = Context.idempotency_key("pointer_unlink", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> unlink_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp unlink_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    type = Context.ok!(PointerLink.from_type(cmd[:target]))
    target = cmd[:target]

    source =
      case Links.fetch(d, actor, type, target, d.scope) do
        {:ok, source} -> source
        :error -> Context.fail!(:not_found, "#{type} #{target} not found")
      end

    :ok = Support.owner!(d, actor, area.id, "unlinks its pointers")
    :ok = Context.writable_area!(d, Context.must_area(d, source.area))
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      pointer = Support.visible!(d, actor, seen.id, tx)

      removed? =
        Enum.any?(
          d.pointers.links_of(tx, pointer.id),
          &(&1.from_type == type and &1.from_id == target)
        )

      if removed? do
        :ok = d.pointers.delete_link(tx, pointer.id, type, target)
        detail = %{type: type, target: target}

        :ok =
          d.pointers.save(
            tx,
            Pointer.record(pointer, :unlinked, detail, %{by: actor.id, at: Context.now(d)})
          )

        Context.emit(ctx, tx, "PointerUnlinked", "pointer:#{pointer.id}", area.id, detail)
      end

      result = %{pointer_id: pointer.id, target: target, type: type, removed: removed?}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end
end
