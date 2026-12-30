defmodule Tejente.Knowledge.Forms.Application.PurgeSpam do
  @moduledoc "form_spam (FM18): background process that removes the data of spam marked 30 days ago."
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.Submission
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @kept_seconds 30 * 86_400

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, _opts \\ %{}) do
    Context.run(fn ->
      by = DateTime.add(Context.now(d), -@kept_seconds)
      {d, due} = Deps.deciding(d, & &1.forms.unpurged_spam(&1.scope, by))
      %{purged: due |> Enum.map(&purge(d, &1, by)) |> Enum.reject(&is_nil/1)}
    end)
  end

  defp purge(d, due, by) do
    ctx = Context.new(d, Context.scheduler())

    d.uow.in_area(d.scope, due.area, fn tx ->
      sent = d.forms.get_submission(tx, due.id)

      # it may have been deleted meanwhile
      if sent && sent.state == :spam && sent.data && DateTime.compare(sent.spam_at, by) != :gt do
        :ok = d.forms.save_submission(tx, Submission.purge(sent))
        form = d.forms.get(tx, sent.form_id)
        Support.emit(ctx, tx, "SubmissionPurged", form, %{submission_id: sent.id})
        sent.id
      end
    end)
  end
end
