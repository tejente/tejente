defmodule Tejente.Knowledge.Cases.Application.FromForm do
  @moduledoc """
  The case a form submission opens (FM39-FM45), the port `CaseOpener` of the forms. The network opens it: it
  is its author and that of its works, whoever sent gets no right over it, and the responsible is always
  told, spending nobody's handoffs. It opens on the approved version of the workflow of the area of the
  form, with the work of its first phase or, when the destination says so, with that one done.

  Whoever is told after the case is stored: a handoff that fails then is logged, never told as a case that
  could not be opened, and is sent by the same `requestId` of the submission sent again, as with
  `case-start`.

  It runs on its own, after the submission is stored. One submission opens one case at most: it is read
  again under the lock of the area. A case that cannot be opened leaves the reason with the submission,
  which never holds submitted data.
  """
  @behaviour Tejente.Knowledge.Forms.Domain.CaseOpener

  alias Tejente.Knowledge.Cases.Application.{Cancel, Support}
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Forms.Domain.{CaseCode, Destination, Submission}
  alias Tejente.Knowledge.Handoffs.Application.Support, as: Network
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.{Notify, Unblock}
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Domain.WorkflowVersion

  require Logger

  @max_name 200
  @max_prefix 100
  @code_tries 20
  @unexpected "an unexpected error: try again"

  @impl true
  def open(%Deps{} = d, submission_id, opts) do
    d = as_network(d)

    case Context.run(fn -> run(d, submission_id, opts) end) do
      {:ok, nil} -> {:ok, :nothing}
      {:ok, result} -> {:ok, result}
      {:error, %DomainError{message: why}} -> note(d, submission_id, why)
    end
  rescue
    # its message could hold part of what was sent: only the kind is logged
    error ->
      Logger.error("form case not opened (#{inspect(error.__struct__)}) #{submission_id}")
      note(as_network(d), submission_id, @unexpected)
  end

  @spam "Spam: the form submission that opened it was marked as spam"
  # what the network and its processes write by themselves is nobody touching it
  @automatic ["system", "system:scheduler"]

  @impl true
  def untouched?(%Deps{} = d, reader, case_id) do
    case d.cases.get(reader, case_id) do
      %Case{state: :open, attachments: []} = c ->
        Enum.all?(c.history, &(&1.by in @automatic)) and
          reader
          |> d.work.get_many(Enum.map(c.steps, & &1.work_id))
          |> Enum.all?(&untouched_work?(d, &1))

      _ ->
        false
    end
  end

  # its notes are counted with the removed ones: somebody wrote
  defp untouched_work?(d, work),
    do:
      work.claim == nil and Enum.all?(work.history, &(&1.by in @automatic)) and
        d.work_notes.count(d.scope, work.id) == 0

  @impl true
  def cancel_untouched(%Deps{} = d, ctx, tx, case_id) do
    if untouched?(d, tx, case_id) do
      {_case, closed} = Cancel.down(d, ctx, tx, d.cases.get(tx, case_id), @spam)
      {:cancelled, closed}
    else
      :left
    end
  end

  @impl true
  def closed(%Deps{} = d, work_ids), do: Unblock.closed(d, work_ids)

  # nothing of who sent goes into what the opening writes, not even the name of their key
  defp as_network(d), do: %{d | scope: %{d.scope | caller: %{actor: Network.system_id()}}}

  defp note(d, submission_id, why) do
    with %Submission{} = seen <- d.forms.get_submission(d.scope, submission_id) do
      d.uow.in_area(d.scope, seen.area, &keep_reason(d, &1, submission_id, why))
    end

    {:error, why}
  rescue
    error ->
      Logger.error("form case reason not saved (#{inspect(error.__struct__)}) #{submission_id}")
      {:error, why}
  end

  defp keep_reason(d, tx, submission_id, why) do
    case d.forms.get_submission(tx, submission_id) do
      %{case_id: nil, state: :received} = sent ->
        d.forms.save_submission(tx, Submission.not_opened(sent, why))

      _ ->
        :ok
    end
  end

  defp run(d, submission_id, opts) do
    seen = d.forms.get_submission(d.scope, submission_id)
    version = seen && d.forms.get_version(d.scope, seen.form_id, seen.version)

    case version do
      %{destination: %{}} -> hand_off(d, seen, locked(d, seen), opts)
      _ -> nil
    end
  end

  defp locked(d, seen) do
    ctx = Context.new(d, Network.system_actor())
    key = Context.idempotency_key("form_case", seen.id)

    d.uow.in_area(d.scope, seen.area, fn tx ->
      sent = d.forms.get_submission(tx, seen.id)

      cond do
        sent.case_id -> d.idempotency.get(d.scope, key)
        sent.state != :received -> nil
        true -> create(d, ctx, tx, sent, key)
      end
    end)
  end

  # after the transaction, as case-start does: a retry sends what failed and repeats nothing
  defp hand_off(_d, _sent, nil, _opts), do: nil

  defp hand_off(d, sent, %{notify: notify} = result, opts) do
    if notify, do: tell(d, sent, result, opts)
    Map.take(result, [:case_id])
  end

  # the case is stored by now: a failure here leaves it, and is only logged, by its kind
  defp tell(d, sent, result, opts) do
    work = d.work.get(d.scope, result.work_id)

    for %{status: {:failed, code}} <-
          Notify.run(d, :network, work, [result.notify], "form_case:#{sent.id}", opts),
        # another try at the same time sent it
        code != :duplicate_request,
        do: Logger.error("form case handoff not sent (#{code}) #{sent.id}")
  rescue
    error ->
      Logger.error("form case handoff not sent (#{inspect(error.__struct__)}) #{sent.id}")
  end

  defp create(d, ctx, tx, sent, key) do
    :ok = Context.writable!(d)
    area = Context.must_area(d, sent.area)
    :ok = Context.writable_area!(d, area)
    form = d.forms.get(tx, sent.form_id)
    version = d.forms.get_version(tx, form.id, sent.version)
    destination = version.destination
    workflow = live!(d, tx, area.id)
    [first | _] = workflow.phases
    born = born!(workflow, destination)

    # asked before anything is written: a submission waits rather than leave a case nobody can go on with
    to = born && responsible!(d, area.id, born)
    completes? = destination.completes_first_phase
    code = code!(d, tx, form.id, @code_tries)
    at = Context.now(d)

    c =
      Case.start(%{
        id: Context.next_id(d, "case"),
        area: area.id,
        workflow_id: workflow.workflow_id,
        version_id: workflow.id,
        version: workflow.number,
        name: name(version, destination, sent, code),
        author: Network.system_id(),
        at: at
      })

    {c, work, notify} = start(d, ctx, tx, c, first, if(completes?, do: :nobody, else: to))

    {work_id, notify} =
      if completes?, do: complete(d, ctx, tx, work, at), else: {work.id, notify}

    :ok = d.forms.save_submission(tx, Submission.opened(sent, c.id, code, ctx.actor.id, at))
    processed(ctx, tx, form, sent)

    result = %{case_id: c.id, work_id: work_id, notify: notify}
    :ok = d.idempotency.save(tx, key, result)
    result
  end

  defp processed(ctx, tx, form, sent),
    do:
      Context.emit(ctx, tx, "SubmissionProcessed", "form:#{form.id}", form.area, %{
        form_id: form.id,
        submission_id: sent.id
      })

  defp live!(d, tx, area) do
    with [workflow | _] <- d.workflows.list(tx, %{areas: [area], states: [:active]}),
         %WorkflowVersion{} = version <-
           WorkflowVersion.live(d.workflows.versions(tx, workflow.id)) do
      version
    else
      _ -> Context.fail!(:not_found, "Area #{area} has no approved workflow")
    end
  end

  # the phase the case is born on; nil when the submission completes the only one
  defp born!(workflow, %{completes_first_phase: false}), do: hd(workflow.phases)

  defp born!(workflow, %{completes_first_phase: true}) do
    [first | _] = workflow.phases

    case Destination.blocker(first) do
      nil ->
        first.next && Enum.find(workflow.phases, &(&1.name == first.next))

      why ->
        Context.fail!(
          :invalid_destination,
          "A submission cannot complete the phase #{first.name}: #{why}"
        )
    end
  end

  defp responsible!(d, area, phase) do
    case Support.responsible(d, area, phase.responsible) do
      {:ok, to} ->
        to

      {:error, why} ->
        Context.fail!(
          :responsible_unavailable,
          "Phase #{phase.name} has nobody to do it: #{why}"
        )
    end
  end

  defp code!(_d, _tx, _form, 0),
    do: Context.fail!(:conflict, "No free code was found for the name of the case")

  defp code!(d, tx, form, tries) do
    next = Map.get(d.config, :form_case_code, &CaseCode.random/0)
    code = next.()

    if d.forms.code_taken?(tx, form, code), do: code!(d, tx, form, tries - 1), else: code
  end

  # FM41: the prefix, the code and, of a member, one option, number or date; never free text
  defp name(version, destination, sent, code) do
    prefix = destination.prefix || String.slice(version.name, 0, @max_prefix)
    value = sent.origin != :link && destination.name_field && sent.data[destination.name_field]
    said = if value in [nil, false], do: "", else: " · #{value}"
    String.slice("#{prefix} #{code}#{said}", 0, @max_name)
  end

  # the first phase opens and the case is told as started, in the order of `case-start`
  defp start(d, ctx, tx, c, first, to) do
    {c, work, notify} = Support.open_phase(d, ctx, tx, c, first, to, ctx.actor.id)
    :ok = d.cases.save(tx, c)

    Support.emit(ctx, tx, "CaseStarted", c, %{
      workflow_id: c.workflow_id,
      version: c.version,
      phase: c.phase
    })

    {c, work, notify}
  end

  # FM43: the work of the first phase is done by the submission, and the case goes on as after any close
  defp complete(d, ctx, tx, work, at) do
    reason = "Completed by the form submission"
    closed = Context.ok!(Work.close(work, :done, reason, ctx.actor.id, at))
    :ok = d.work.save(tx, closed)

    Context.emit(ctx, tx, "WorkClosed", "work:#{work.id}", work.area, %{
      outcome: :done,
      reason: reason,
      claim_id: nil
    })

    advance = d.closing.advance(d, ctx, tx, closed, %{outcome: :done})
    {advance[:next_work_id], advance[:notify]}
  end
end
