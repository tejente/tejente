defmodule Tejente.Knowledge.Pointers.Application.Link do
  @moduledoc """
  pointer link (PT17–PT19): hang a claim or an entity on an active pointer, with the note that says how *it* uses
  the pointer. `cmd`: `request_id`, `id` (the pointer), `target` (a `claim_…` or `entity_…`) and `use_note`
  (required, at most 1000; it goes through the forbidden data of both areas).

  Only the owner of the area of the pointer (or a delegate with `approve`), who also sees the claim or entity, in
  areas that take writes, may link or change the note; what is missing and what the actor cannot see answer the
  same `not_found`, and who sees both and is not the owner is `forbidden`. One link per pointer and
  origin: linking again changes the note. Returns `{:ok, %{pointer_id, target, type, created, updated}}`;
  repeating the `request_id` answers the same.
  """
  alias Tejente.Knowledge.Pointers.Application.{Links, Support}
  alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerLink}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> link(d, actor_id, cmd) end)

  defp link(d, actor_id, cmd) do
    key = Context.idempotency_key("pointer_link", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> link_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp link_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = active!(Support.visible!(d, actor, cmd[:id], d.scope))
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    type = Context.ok!(PointerLink.from_type(cmd[:target]))
    source = Links.source!(d, actor, type, cmd[:target], d.scope)
    :ok = Support.owner!(d, actor, area.id, "links its pointers and changes their notes of use")
    source_area = Context.must_area(d, source.area)
    :ok = Context.writable_area!(d, source_area)
    link = Context.ok!(PointerLink.build(seen.id, type, cmd[:target], cmd[:use_note]))
    :ok = Support.forbidden!(d, area, [link.use_note])
    :ok = Support.forbidden!(d, source_area, [link.use_note])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      pointer = active!(Support.visible!(d, actor, seen.id, tx))

      held =
        Enum.find(
          d.pointers.links_of(tx, pointer.id),
          &(&1.from_type == type and &1.from_id == link.from_id)
        )

      created? = held == nil
      updated? = held != nil and held.use_note != link.use_note

      if created? or updated? do
        :ok = d.pointers.put_link(tx, link)
        detail = %{type: type, target: link.from_id}

        :ok =
          d.pointers.save(
            tx,
            Pointer.record(pointer, :linked, detail, %{by: actor.id, at: Context.now(d)})
          )

        Context.emit(ctx, tx, "PointerLinked", "pointer:#{pointer.id}", area.id, detail)
      end

      result = %{
        pointer_id: pointer.id,
        target: link.from_id,
        type: type,
        created: created?,
        updated: updated?
      }

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp active!(%Pointer{state: :active} = pointer), do: pointer

  defp active!(%Pointer{} = pointer),
    do:
      Context.fail!(
        :invalid_transition,
        "Pointer #{pointer.id} is #{pointer.state}: only an active pointer is linked"
      )
end
