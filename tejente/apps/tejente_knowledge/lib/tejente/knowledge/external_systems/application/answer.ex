defmodule Tejente.Knowledge.ExternalSystems.Application.Answer do
  @moduledoc """
  What an external system does with the code of its phase (ADR-143): `:note`, `:close` or `:block`.

  The authority is the code and reaches its work only: no actor, role or permission is asked for, so nothing
  here reads or touches another work, and what a person is asked before closing or blocking is asked too
  (branch, approval, waiting for other works, forbidden data). The code is checked against what is stored now,
  again under the lock of the area: a code that is wrong, of another network or work, past its 7 days, of an
  earlier generation, ended, or of a system that may not be told any more is `invalid_code`, alike.

  `cmd`: `:note` takes `text` and `id` (what the sender repeats safely by); `:close` `reason`, `note` and
  `branch`; `:block` `reason`. Returns `{:ok, %{work, case}}`, their states and nothing else. Repeating a
  `:close` or a `:block` that was done answers the same and does nothing; on a work somebody else ended, or no
  longer the system's, it is `work_ended`.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.PhaseWork
  alias Tejente.Knowledge.ExternalSystems.Domain.{Delivery, ExternalSystem, PhaseCode}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, PhaseActor}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.{Notify, Unblock, Waiting}
  alias Tejente.Knowledge.Work.Application.Support, as: WorkSupport
  alias Tejente.Knowledge.Work.Domain.{Work, WorkNote}

  # the notes a system leaves on the work of a phase
  @max_notes 20
  @max_note_id 100

  # signed when there is no delivery, so that a code that names none is compared as any other
  @nobody %Delivery{id: "msg_0", system_id: "extsys_0", work_id: "work_0", visit: 1}

  @spec run(Deps.t(), :note | :close | :block, term(), map()) ::
          {:ok, %{work: atom(), case: atom()}} | {:error, DomainError.t()}
  def run(%Deps{} = d, action, code, cmd) when action in [:note, :close, :block] do
    Context.run(fn -> answer(d, action, code, cmd) end)
  end

  @doc """
  The notice and generation a code is of, when it is worth: what requests are counted by, however they write
  it. It reads and changes nothing.
  """
  @spec identify(Deps.t(), term()) ::
          {:ok, {String.t(), non_neg_integer()}} | {:error, DomainError.t()}
  def identify(%Deps{} = d, code) do
    Context.run(fn ->
      delivery = authenticate!(d, d.scope, code, Context.now(d))
      {delivery.id, delivery.generation}
    end)
  end

  defp answer(d, action, code, cmd) do
    now = Context.now(d)
    seen = authenticate!(d, d.scope, code, now)
    :ok = Context.writable!(d)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    # cleaned once, before any check: what is looked at is what is kept
    input = input!(d, area, action, Map.new(cmd, fn {field, value} -> {field, clean(value)} end))

    done =
      d.uow.in_area(d.scope, area.id, fn tx ->
        # again, against what is committed: a resend, a disable or a hand over at once wins or loses whole
        delivery = authenticate!(d, tx, code, now)
        perform(d, tx, action, delivery, input, now)
      end)

    after_commit(d, done)
    done.answer
  end

  # ── the code ────────────────────────────────────────────────────────────────

  defp authenticate!(d, reader, code, now) do
    {network, id, mac} = parsed(code)

    found = d.deliveries.get(reader, id)
    delivery = if found && Delivery.phase?(found), do: found, else: @nobody
    expected = d.phase_signer.mac(PhaseCode.material(d.scope.network_id, delivery))

    signed? =
      byte_size(mac) == byte_size(expected) and :crypto.hash_equals(expected, mac) and
        network == d.scope.network_id

    if signed? and delivery != @nobody and worth?(d, delivery, now),
      do: delivery,
      else: invalid!()
  end

  defp parsed(code) do
    case PhaseCode.parse(code) do
      {:ok, network, id, mac} -> {network, id, mac}
      :error -> {"", "", ""}
    end
  end

  # no detail: which of these failed is not for who holds a bad code
  defp worth?(d, delivery, now) do
    system = d.external_systems.get(d.scope, delivery.system_id)

    is_nil(delivery.code_ended_at) and sent?(delivery) and
      DateTime.after?(PhaseCode.expires_at(delivery, now), now) and system != nil and
      ExternalSystem.allows?(system, delivery.area) and
      d.network_status.status(d.scope) != :deleted
  end

  # delivered, or out right now: a system may answer before it answers the notice
  defp sent?(%{first_delivered_at: %DateTime{}}), do: true
  defp sent?(%{state: :waiting, attempts: attempts}), do: attempts > 0
  defp sent?(_delivery), do: false

  defp invalid!, do: Context.fail!(:invalid_code, "This code is not valid")

  # ── what the system sends ───────────────────────────────────────────────────

  defp input!(d, area, :note, cmd) do
    text = WorkSupport.note!(string!(cmd[:text], "text"))
    :ok = WorkSupport.forbidden!(d, area, [text], "note")
    %{text: text, id: note_id!(cmd[:id])}
  end

  defp input!(d, area, :close, cmd) do
    reason = reason!(d, area, cmd)
    note = optional_note!(d, area, cmd[:note])
    %{reason: reason, note: note, branch: branch!(cmd[:branch])}
  end

  defp input!(d, area, :block, cmd), do: %{reason: reason!(d, area, cmd)}

  defp reason!(d, area, cmd) do
    reason = WorkSupport.reason!(string!(cmd[:reason], "reason"), true)
    :ok = WorkSupport.forbidden!(d, area, [reason])
    reason
  end

  # the NULs, which are not kept
  defp clean(value) when is_binary(value), do: String.replace(value, <<0>>, "")
  defp clean(value), do: value

  defp optional_note!(_d, _area, note) when note in [nil, ""], do: nil

  defp optional_note!(d, area, note) do
    text = WorkSupport.note!(string!(note, "note"))
    :ok = WorkSupport.forbidden!(d, area, [text], "note")
    text
  end

  defp string!(value, _field) when is_binary(value) or is_nil(value), do: value
  defp string!(_value, field), do: Context.fail!(:invalid_input, "#{field} is a text")

  defp note_id!(nil), do: nil

  defp note_id!(id) when is_binary(id) and id != "" do
    if String.length(id) <= @max_note_id, do: id, else: bad_note_id!()
  end

  defp note_id!(_id), do: bad_note_id!()

  defp bad_note_id!,
    do: Context.fail!(:invalid_input, "id is a text of #{@max_note_id} characters at most")

  defp branch!(branch) when branch in [nil, "yes", "no"], do: branch
  defp branch!(_branch), do: Context.fail!(:invalid_input, "branch is yes or no")

  # ── under the lock ──────────────────────────────────────────────────────────

  defp perform(d, tx, action, delivery, input, now) do
    case repeated(d, tx, action, delivery, input) do
      nil ->
        work = d.work.get(tx, delivery.work_id)
        c = d.cases.get(tx, delivery.case_id)

        if not PhaseWork.held?(delivery, work, c),
          do: Context.fail!(:work_ended, "This work has ended: there is nothing left to do on it")

        ctx = Context.new(d, PhaseActor.of(delivery.system_id))
        call = %{d: d, tx: tx, ctx: ctx, delivery: delivery, now: now, c: c}
        done = act(call, action, work, input)
        :ok = remember(call, action, input, done)
        done

      done ->
        done
    end
  end

  # a close and a block once by code and generation; a note once by the id its sender gave
  defp key(:note, delivery, %{id: id}),
    do: key_of("note", delivery, Base.encode16(:crypto.hash(:sha256, id), case: :lower))

  defp key(action, delivery, _input), do: key_of(Atom.to_string(action), delivery, "")

  defp key_of(action, delivery, extra),
    do:
      Context.idempotency_key(
        "external_#{action}",
        "#{delivery.id}:#{delivery.generation}:#{extra}"
      )

  defp repeated(_d, _tx, :note, _delivery, %{id: nil}), do: nil

  defp repeated(d, tx, :note, delivery, input) do
    case d.idempotency.get(tx, key(:note, delivery, input)) do
      nil ->
        nil

      %{digest: digest, done: done} ->
        if digest != digest(input.text),
          do:
            Context.fail!(
              :note_id_used,
              "A note with that id was already added with another text"
            )

        done
    end
  end

  defp repeated(d, tx, action, delivery, input),
    do: d.idempotency.get(tx, key(action, delivery, input))

  defp remember(_call, :note, %{id: nil}, _done), do: :ok

  defp remember(%{d: d, tx: tx, delivery: delivery}, :note, input, done),
    do:
      d.idempotency.save(tx, key(:note, delivery, input), %{
        digest: digest(input.text),
        done: done
      })

  defp remember(%{d: d, tx: tx, delivery: delivery}, action, input, done),
    do: d.idempotency.save(tx, key(action, delivery, input), done)

  defp digest(text), do: Base.encode16(:crypto.hash(:sha256, text), case: :lower)

  # what is answered and what is left for after the commit
  defp done(c_state, work_state, work_id, delivery, advance \\ nil),
    do: %{
      answer: %{work: work_state, case: c_state},
      work_id: work_id,
      system: delivery.system_id,
      request_id: "external:#{delivery.id}:#{delivery.generation}",
      advance: advance
    }

  defp act(call, :note, work, input) do
    :ok = add_note(call, work, input.text)
    done(call.c.state, work.state, work.id, call.delivery)
  end

  defp act(call, :close, work, input) do
    %{d: d, tx: tx, ctx: ctx, delivery: delivery, now: now} = call
    cmd = %{branch: input.branch, outcome: :done}
    # no `decide`: a phase that needs approval is for a person
    :ok = d.closing.check!(d, work, :done, cmd, %{})
    if input.note, do: :ok = add_note(call, work, input.note)

    {work, recorded} = d.closing.record(d, work, :done, delivery.system_id, now)

    closed =
      Context.ok!(Work.close(work, :done, input.reason, delivery.system_id, now, recorded))

    :ok = d.work.save(tx, closed)

    event =
      Context.emit(ctx, tx, "WorkClosed", "work:#{work.id}", work.area, %{
        outcome: :done,
        reason: closed.result.reason,
        claim_id: nil
      })

    # a case a form opened has no member as author (FM45)
    if Work.member?(closed.author),
      do:
        Context.notify(
          ctx,
          tx,
          closed.author,
          event,
          "Trabajo cerrado (done): #{closed.title} (#{closed.id})"
        )

    advance = d.closing.advance(d, ctx, tx, closed, cmd)
    done(advance.state, :done, work.id, delivery, advance)
  end

  defp act(call, :block, work, input) do
    %{d: d, tx: tx, ctx: ctx, delivery: delivery} = call
    started = started!(call, work)
    blocked = Context.ok!(move(call, started, :blocked, input.reason))
    :ok = d.closing.check_block!(d, blocked, %{})
    :ok = d.work.save(tx, blocked)
    state_changed(call, blocked, input.reason)
    advance = d.closing.blocked(d, ctx, tx, blocked, input.reason)
    # the blocked exit closes the work
    left = d.work.get(tx, work.id)
    done(d.cases.get(tx, delivery.case_id).state, left.state, work.id, delivery, advance)
  end

  # a work nobody started yet is started first, as a person's is before it is blocked (WK33)
  defp started!(call, %Work{state: :open} = work) do
    if Waiting.waiting?(call.d, work, call.tx),
      do: Context.fail!(:work_waiting, "This work waits for other works: it cannot start yet")

    started = Context.ok!(move(call, work, :in_progress, nil))
    state_changed(call, started, nil)
    started
  end

  defp started!(_call, work), do: work

  defp move(%{delivery: delivery, now: now}, work, to, reason),
    do: Work.move(work, to, delivery.system_id, now, reason)

  defp state_changed(%{ctx: ctx, tx: tx}, work, reason) do
    Context.emit(ctx, tx, "WorkStateChanged", "work:#{work.id}", work.area, %{
      to: work.state,
      reason: reason
    })
  end

  defp add_note(%{d: d, tx: tx, ctx: ctx, delivery: delivery, now: now}, work, text) do
    count = d.work_notes.count(tx, work.id)
    kept = d.work_notes.page(tx, work.id, nil, WorkNote.max_per_work())
    theirs = Enum.count(kept, &(&1.author == delivery.system_id))

    if theirs >= @max_notes or count >= WorkNote.max_per_work(),
      do: Context.fail!(:notes_limit, "This work takes no more notes")

    note = %WorkNote{
      id: Context.next_id(d, "note"),
      work_id: work.id,
      n: count + 1,
      author: delivery.system_id,
      agent: nil,
      text: text,
      at: now
    }

    :ok = d.work_notes.add(tx, note)

    Context.emit(ctx, tx, "WorkNoteAdded", "work:#{work.id}", work.area, %{note_id: note.id})
    :ok
  end

  # ── after the commit ────────────────────────────────────────────────────────

  # As `work close` does, with what goes sent by the network: a repeat sends nothing twice.
  defp after_commit(_d, %{advance: nil}), do: :ok

  defp after_commit(d, %{advance: advance, work_id: id, request_id: request_id}) do
    with %{next_work_id: next, notify: to} when is_binary(next) <- advance,
         do: Notify.run(d, :network, d.work.get(d.scope, next), [to], request_id, %{})

    result = %{case: advance, work_id: id}
    _ = d.closing.after_close(d, :network, result, request_id, %{})
    Unblock.closed(d, [id])
  end
end
