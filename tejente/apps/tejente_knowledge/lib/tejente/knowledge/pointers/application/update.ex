defmodule Tejente.Knowledge.Pointers.Application.Update do
  @moduledoc """
  pointer update (PT3, PT12, PT14): change the `name` and the `description` of a pointer directly, with no approval,
  leaving the trace of who, when and what in its history. Whoever knows the pointer exists edits it while it is
  `proposed` or `active`. What an agent executes is not edited here: changing the instructions is `revise`, and the
  owner approves it.

  `cmd`: `request_id`, `id` and `name` and/or `description`. Both go through the forbidden data of the area.
  Returns `{:ok, %{pointer_id, changed}}`; repeating the `request_id` answers the same and changes nothing.
  """
  alias Tejente.Knowledge.Pointers.Application.{Indexing, Support}
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> update(d, actor_id, cmd) end)

  defp update(d, actor_id, cmd) do
    key = Context.idempotency_key("pointer_update", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> update_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp update_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    instructions_are_revised!(cmd)
    changes = cmd |> Map.take([:name, :description]) |> Map.reject(fn {_k, v} -> is_nil(v) end)

    if changes == %{},
      do:
        Context.fail!(
          :invalid_input,
          "update needs name or description. The instructions an agent follows change with revise"
        )

    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :write)
    :ok = Support.forbidden!(d, area, [changes[:name], changes[:description]])
    ctx = Context.new(d, actor)

    result = save(d, actor, ctx, area, seen, changes, key)
    # outside the transaction: an embedding is an external call
    if result.changed != [], do: Indexing.refresh(d, result.pointer_id)
    result
  end

  defp save(d, actor, ctx, area, seen, changes, key) do
    d.uow.in_area(d.scope, area.id, fn tx ->
      pointer = Support.visible!(d, actor, seen.id, tx)

      {updated, changed} =
        Context.ok!(Pointer.edit(pointer, changes, %{by: actor.id, at: Context.now(d)}))

      if changed != [] do
        :ok = d.pointers.save(tx, updated)
        # the old vector says the old text
        :ok = d.vectors.remove(tx, updated.id)

        Context.emit(ctx, tx, "PointerUpdated", "pointer:#{updated.id}", area.id, %{
          fields: changed
        })
      end

      result = %{pointer_id: updated.id, changed: changed}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp instructions_are_revised!(cmd) do
    case Enum.find(Support.instruction_fields(), &Map.has_key?(cmd, &1)) do
      nil ->
        :ok

      field ->
        Context.fail!(
          :invalid_input,
          "#{field} is an instruction: update only changes name and description. " <>
            "Use pointer revise to propose new instructions; the owner approves them"
        )
    end
  end
end
