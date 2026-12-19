defmodule Tejente.Knowledge.Pointers.Application.Revise do
  @moduledoc """
  pointer revise (PT4, PT5, PT7, PT8, PT12, PT14): proposes new instructions for a pointer. A new `PointerRevision`
  is born `pending`; the owner of the area approves it with `decide` on its `ptrr_…` id. Until then the last
  approved revision rules, and only its author and who can approve in the area know the new one exists. Only one
  revision waits per pointer: asking for a second says which one waits.

  `cmd`: `request_id`, `id` and any of the instruction fields (`mcp`, `locator`, `tool`, `params`, `skill`,
  `procedure`, `access_note`, `contact`). What is sent replaces what rules now, field by field; an empty text,
  `%{}` or an empty object clears one, and the result must still have what the kind of the destination needs. What
  changes goes through the forbidden data of the area.

  Returns `{:ok, %{pointer_id, revision_id, state, changed}}`; repeating the `request_id` answers the same.
  """
  alias Tejente.Knowledge.Pointers.Application.Support
  alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerRevision}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> revise(d, actor_id, cmd) end)

  defp revise(d, actor_id, cmd) do
    key = Context.idempotency_key("pointer_revise", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> revise_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp revise_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :propose)
    given = Support.given(cmd)

    if given == %{},
      do:
        Context.fail!(
          :invalid_input,
          "revise needs the instructions that change: mcp, locator, tool, params, skill, procedure, access_note or contact"
        )

    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      pointer = Support.visible!(d, actor, seen.id, tx)
      destination = Support.destination!(d, actor, pointer.destination, tx)
      revisions = d.pointers.revisions(tx, pointer.id)
      open!(pointer)
      waiting!(pointer, PointerRevision.pending(revisions))
      base = PointerRevision.current(revisions)

      revision =
        Context.ok!(
          PointerRevision.change(
            base,
            given,
            %{
              id: Context.next_id(d, "ptrr"),
              pointer_id: pointer.id,
              area: area.id,
              by: actor.id,
              at: Context.now(d)
            },
            Support.profile(destination)
          )
        )

      changed =
        PointerRevision.diff(
          PointerRevision.instructions(base),
          PointerRevision.instructions(revision)
        )

      checked!(d, actor, area, revision, changed)

      :ok = d.pointers.save_revision(tx, revision)

      :ok =
        d.pointers.save(
          tx,
          Pointer.record(pointer, :revised, %{revision_id: revision.id, fields: changed}, %{
            by: actor.id,
            at: Context.now(d)
          })
        )

      ev =
        Context.emit(ctx, tx, "PointerRevised", "pointer:#{pointer.id}", area.id, %{
          revision_id: revision.id,
          fields: changed
        })

      Context.notify(
        ctx,
        tx,
        area.owner,
        ev,
        "New change of instructions to review in #{area.id}: #{pointer.name} (#{revision.id})"
      )

      result = %{
        pointer_id: pointer.id,
        revision_id: revision.id,
        state: revision.state,
        changed: changed
      }

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp open!(%Pointer{state: state}) when state in [:proposed, :active], do: :ok

  defp open!(%Pointer{} = pointer) do
    Context.fail!(
      :invalid_transition,
      "Pointer #{pointer.id} is #{pointer.state}: only a proposed or an active pointer takes new instructions"
    )
  end

  defp waiting!(_pointer, nil), do: :ok

  defp waiting!(%Pointer{state: :proposed} = pointer, %PointerRevision{} = pending) do
    Context.fail!(
      :revision_pending,
      "Pointer #{pointer.id} is still proposed: its first instructions (#{pending.id}) wait for the owner of the area, " <>
        "who approves the pointer with decide. Revise it once it is active"
    )
  end

  defp waiting!(%Pointer{} = pointer, %PointerRevision{} = pending) do
    Context.fail!(
      :revision_pending,
      "Pointer #{pointer.id} already has a revision waiting for the owner of the area: #{pending.id}. " <>
        "Only one waits at a time: the owner decides it with decide, then propose another"
    )
  end

  # What changed goes through the forbidden data of the area, and a skill is checked when it is written (PT7, PT8).
  defp checked!(d, actor, area, revision, changed) do
    fields = Map.take(Map.from_struct(revision), changed)
    :ok = Support.forbidden!(d, area, PointerRevision.forbidden_texts(fields))
    if :skill in changed, do: Support.skill!(d, actor, revision.skill), else: :ok
  end
end
