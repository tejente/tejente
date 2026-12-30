defmodule Tejente.Knowledge.Forms.Application.Mark do
  @moduledoc """
  form submission-process, submission-spam and submission-delete (FM17): who decides in the area marks a
  submission as done, as spam, or removes its data for good, keeping who and when.

  `cmd`: `request_id`, `id` (the submission), `mark` (`:process`, `:spam` or `:delete`). Returns
  `{:ok, %{submission_id, form_id, state}}`.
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
      Support.replay(d, key, fn -> mark(d, actor_id, cmd, Map.fetch!(@marks, mark), key) end)
    end)
  end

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
      %{submission_id: marked.id, form_id: form.id, state: marked.state}
    end)
  end
end
