defmodule Tejente.Knowledge.Work.Application.AddNote do
  @moduledoc """
  work note (SPRINT-138, WK24): leaves a note on how a work goes. `cmd`: `request_id`, `id` and `note` (1 to
  2,000 characters, through the forbidden data of the area).

  Only who may change the work writes one, also while another key holds it, which keeps it; a note of the
  holder renews its lease while it lasts. A closed work takes none, and a work keeps at most 200, removed ones
  included. The note changes nothing of the work. Returns `{:ok, %{work_id, note_id}}`.

  The calling key comes in `opts` (`key`, `key_id`): its name is the agent of the note, none from the web.
  Who repeats a request is answered only while they may still write on that work.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.Support
  alias Tejente.Knowledge.Work.Domain.{Work, WorkNote}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> add(d, actor_id, cmd, opts) end)

  defp add(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("work_note", cmd.request_id)
    actor = Context.resolve!(d, actor_id)

    case d.idempotency.get(d.scope, key) do
      nil -> add_new(d, actor, cmd, key, Support.key(opts))
      previous -> repeated!(d, actor, previous, d.scope)
    end
  end

  defp repeated!(d, actor, previous, reader) do
    work = Support.visible!(d, actor, previous.work_id, reader)
    :ok = Support.require_manager!(d, actor, work)
    previous
  end

  defp add_new(d, actor, cmd, key, caller) do
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = may_write!(d, actor, seen)
    text = Support.note!(cmd[:note])
    :ok = Support.forbidden!(d, area, [text], "note")

    d.uow.in_area(d.scope, area.id, fn tx ->
      case d.idempotency.get(tx, key) do
        nil ->
          work = Support.visible!(d, actor, seen.id, tx)
          :ok = Context.writable_area!(d, Context.must_area(d, work.area))
          :ok = may_write!(d, actor, work)
          result = write(d, tx, actor, work, text, caller)
          :ok = d.idempotency.save(tx, key, result)
          result

        previous ->
          repeated!(d, actor, previous, tx)
      end
    end)
  end

  # asked before the lock and again under it: who manages the work and whether it still takes notes
  defp may_write!(d, actor, %Work{} = work) do
    :ok = Support.require_manager!(d, actor, work)

    if Work.open?(work),
      do: :ok,
      else:
        Context.fail!(
          :invalid_transition,
          "Work #{work.id} is #{work.state}: a closed work takes no more notes"
        )
  end

  defp write(d, tx, actor, work, text, caller) do
    count = d.work_notes.count(tx, work.id)

    if count >= WorkNote.max_per_work(),
      do:
        Context.fail!(
          :invalid_input,
          "A work keeps at most #{WorkNote.max_per_work()} notes, removed ones included"
        )

    now = Context.now(d)

    note = %WorkNote{
      id: Context.next_id(d, "note"),
      work_id: work.id,
      n: count + 1,
      author: actor.id,
      agent: if(Work.web?(caller), do: nil, else: caller.name),
      text: text,
      at: now
    }

    :ok = d.work_notes.add(tx, note)
    :ok = renew(d, tx, work, caller, now)

    Context.emit(Context.new(d, actor), tx, "WorkNoteAdded", "work:#{work.id}", work.area, %{
      note_id: note.id
    })

    %{work_id: work.id, note_id: note.id}
  end

  defp renew(d, tx, work, caller, now) do
    case Work.renew(work, caller, now) do
      ^work ->
        :ok

      renewed ->
        :ok = d.work.save(tx, renewed)
        Support.claim_changed(d, tx)
    end
  end
end
