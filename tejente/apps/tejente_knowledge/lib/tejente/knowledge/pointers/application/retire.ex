defmodule Tejente.Knowledge.Pointers.Application.Retire do
  @moduledoc """
  pointer retire (PT23): the owner of the area (or a delegate with `approve`) takes an active pointer out, with a
  reason. It leaves every answer, its links are removed and its history keeps what was unlinked. A pointer is
  never deleted and retiring is not undone: a new one is proposed.

  `cmd`: `request_id`, `id` and `reason` (required, at most 1000; through the forbidden data of the area).
  Returns `{:ok, %{pointer_id, state, unlinked}}`, `unlinked` being how many links the actor saw go; repeating
  the `request_id` answers the same.
  """
  alias Tejente.Knowledge.Pointers.Application.{Links, Support}
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> retire(d, actor_id, cmd) end)

  defp retire(d, actor_id, cmd) do
    key = Context.idempotency_key("pointer_retire", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> retire_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp retire_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)

    :ok = Support.owner!(d, actor, area.id, "retires its pointers")

    :ok = Support.forbidden!(d, area, [cmd[:reason]])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      pointer = Support.visible!(d, actor, seen.id, tx)
      links = d.pointers.links_of(tx, pointer.id)
      unlinked = Enum.map(links, &%{type: &1.from_type, id: &1.from_id})

      retired =
        Context.ok!(Pointer.retire(pointer, actor.id, Context.now(d), cmd[:reason], unlinked))

      for link <- links,
          do: :ok = d.pointers.delete_link(tx, pointer.id, link.from_type, link.from_id)

      :ok = d.pointers.save(tx, retired)
      :ok = d.vectors.remove(tx, pointer.id)

      Context.emit(ctx, tx, "PointerRetired", "pointer:#{pointer.id}", area.id, %{
        unlinked: unlinked
      })

      result = %{
        pointer_id: pointer.id,
        state: retired.state,
        unlinked: Enum.count(links, &Links.seen?(d, actor, &1.from_type, &1.from_id, tx))
      }

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end
end
