defmodule Tejente.Knowledge.Forms.Application.Mark do
  @moduledoc """
  form submission-process, submission-spam and submission-delete (FM17): who decides in the area marks a
  submission as done, as spam, or removes its data for good, keeping who and when. `process` of one whose
  form has a destination and has no case yet tries to open it again (FM42), and fails with the reason; of one whose case is open it
  answers that case.
  `spam` of one that opened a case cancels it when nobody has started or changed it (FM52), and says so in
  `case`: `:cancelled` or `:left`.

  `cmd`: `request_id`, `id` (the submission), `mark` (`:process`, `:spam` or `:delete`). Returns
  `{:ok, %{submission_id, form_id, state}}`, with `case_id` of the case it opened.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.Submission
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @marks %{
    process: {&Submission.process/3, "SubmissionProcessed"},
    spam: {&Submission.spam/3, "SubmissionSpam"},
    delete: {&Submission.delete/3, "SubmissionDeleted"}
  }

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, %{mark: mark} = cmd, _opts \\ %{}) do
    Support.quietly("form submission-#{mark}", fn -> once(d, actor_id, cmd) end)
  end

  defp once(d, actor_id, %{mark: mark} = cmd) do
    Context.run(fn ->
      key = Context.idempotency_key("form_#{mark}", cmd.request_id)

      d
      |> Support.replay(key, fn -> fresh(d, actor_id, cmd, key) end)
      |> unblock(d)
    end)
  end

  # the works that waited for those a cancellation closed, also on a replay: telling them twice tells nothing
  defp unblock(result, d) do
    {closed, result} = Map.pop(result, :closed, [])
    if closed != [], do: d.case_opener.closed(d, closed)
    result
  end

  defp fresh(d, actor_id, %{mark: :process} = cmd, key) do
    case to_process(d, actor_id, cmd[:id]) do
      :open -> open_case(d, cmd, key)
      # its case is open already: also when the answer of who opened it was never kept
      {:opened, sent} -> Context.compact(view(sent))
      :mark -> mark(d, actor_id, cmd, Map.fetch!(@marks, :process), key)
    end
  end

  defp fresh(d, actor_id, %{mark: mark} = cmd, key),
    do: mark(d, actor_id, cmd, Map.fetch!(@marks, mark), key)

  # asked after checking that the actor decides, so nobody else learns anything of the submission
  defp to_process(d, actor_id, id) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {sent, _} = Support.submission!(d, actor, id, d.scope)

    cond do
      sent.case_id != nil and sent.state == :processed ->
        {:opened, sent}

      sent.state == :received and
          match?(%{destination: %{}}, d.forms.get_version(d.scope, sent.form_id, sent.version)) ->
        :open

      true ->
        :mark
    end
  end

  defp open_case(d, cmd, key) do
    case d.case_opener.open(d, cmd.id, %{}) do
      {:ok, _} ->
        sent = d.forms.get_submission(d.scope, cmd.id)
        result = Context.compact(view(sent))
        :ok = d.uow.in_area(d.scope, sent.area, &d.idempotency.save(&1, key, result))
        result

      {:error, why} ->
        Context.fail!(:case_not_opened, "The case could not be opened: #{why}")
    end
  end

  defp view(sent),
    do: %{submission_id: sent.id, form_id: sent.form_id, state: sent.state, case_id: sent.case_id}

  defp mark(d, actor_id, cmd, {change, type}, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {sent, _} = Support.submission!(d, actor, cmd[:id], d.scope)
    ctx = Context.new(d, actor)

    Support.once(d, sent.area, key, fn tx ->
      {sent, form} = Support.submission!(d, actor, sent.id, tx)
      marked = Context.ok!(change.(sent, actor.id, Context.now(d)))
      :ok = d.forms.save_submission(tx, marked)
      Support.emit(ctx, tx, type, form, %{submission_id: marked.id})
      result = %{submission_id: marked.id, form_id: form.id, state: marked.state}
      cancel(d, ctx, tx, marked, cmd.mark, result)
    end)
  end

  defp cancel(d, ctx, tx, %{case_id: id}, :spam, result) when is_binary(id) do
    case d.case_opener.cancel_untouched(d, ctx, tx, id) do
      {:cancelled, closed} ->
        Map.merge(result, %{case_id: id, case: :cancelled, closed: closed})

      :left ->
        Map.merge(result, %{case_id: id, case: :left})
    end
  end

  defp cancel(_d, _ctx, _tx, _sent, _mark, result), do: result
end
