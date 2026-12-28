defmodule Tejente.Knowledge.Work.Application.RemoveNote do
  @moduledoc """
  work note-remove (SPRINT-138, WK26): the author of a note or the owner of the area takes it off, also in a
  closed work. `cmd`: `request_id`, `id` and `note_id`. The text is deleted; the note stays in its place with
  who wrote it and when, and who removed it and when. Removing what is already removed changes nothing.
  Returns `{:ok, %{work_id, note_id}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.Support
  alias Tejente.Knowledge.Work.Domain.WorkNote

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> remove(d, actor_id, cmd) end)

  defp remove(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)

    d.uow.in_area(d.scope, area.id, fn tx ->
      work = Support.visible!(d, actor, seen.id, tx)
      :ok = Context.writable_area!(d, Context.must_area(d, work.area))
      note = note!(d, tx, work, cmd[:note_id])
      :ok = may_remove!(d, actor, work, note)
      if not WorkNote.removed?(note), do: take_off(d, tx, actor, work, note)
      %{work_id: work.id, note_id: note.id}
    end)
  end

  defp note!(d, tx, work, id) do
    (is_binary(id) && d.work_notes.get(tx, work.id, id)) ||
      Context.fail!(:not_found, "Note #{id} not found")
  end

  defp may_remove!(d, actor, work, note) do
    if note.author == actor.id or Support.owner?(d, actor, work.area),
      do: :ok,
      else:
        Context.fail!(
          :forbidden,
          "Only its author and the owner of the area remove note #{note.id}"
        )
  end

  defp take_off(d, tx, actor, work, note) do
    :ok = d.work_notes.remove(tx, note.id, actor.id, Context.now(d))

    Context.emit(Context.new(d, actor), tx, "WorkNoteRemoved", "work:#{work.id}", work.area, %{
      note_id: note.id
    })
  end
end
