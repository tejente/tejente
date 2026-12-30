defmodule Tejente.Knowledge.Forms.Application.Submissions do
  @moduledoc """
  form submissions (FM17): the bag of a form, newest first, for who decides in the area.

  `cmd`: `id`; `states`, `origin`, `link`, `since` and `until` (both included) filter; `limit` (1–100, default 20),
  `cursor`. Returns `{:ok, %{form_id, submissions, versions, next_cursor, notice}}`, `versions` with the
  fields of each version the page holds.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.Submission
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> list(d, actor_id, cmd) end) end)

  defp list(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    form = Support.decider!(d, actor, cmd[:id], d.scope)
    limit = Page.limit!(cmd[:limit], 20, 100)

    page = %{
      form_id: form.id,
      limit: limit + 1,
      states: states!(cmd[:states]),
      origin: origin!(cmd[:origin]),
      link: link!(cmd[:link]),
      since: cmd[:since],
      until: cmd[:until],
      before: Page.cursor!(:form_submissions, cmd[:cursor], &is_integer/1)
    }

    {shown, more} = d.scope |> d.forms.list_submissions(page) |> Enum.split(limit)
    numbers = MapSet.new(shown, & &1.submission.version)

    versions =
      for v <- d.forms.versions(d.scope, form.id),
          v.number in numbers,
          do: version_view(v)

    Context.compact(%{
      form_id: form.id,
      submissions: Enum.map(shown, &Support.submission_view(&1.submission)),
      versions: versions,
      next_cursor: if(more != [], do: Page.encode(:form_submissions, List.last(shown).seq)),
      notice: Support.outside_notice()
    })
  end

  # `opens_case` says that processing a submission of it without a case opens one
  defp version_view(v) do
    view = %{number: v.number, fields: Support.fields_view(v.fields)}
    if v.destination, do: Map.put(view, :opens_case, true), else: view
  end

  defp states!(states) when states in [nil, []], do: nil

  defp states!(states) do
    if Enum.all?(states, &(&1 in Submission.states())),
      do: states,
      else: Context.fail!(:invalid_input, "states takes #{Enum.join(Submission.states(), ", ")}")
  end

  defp link!(nil), do: nil

  defp link!(id) do
    if Support.askable?(id), do: id, else: Context.fail!(:invalid_input, "link is a link id")
  end

  defp origin!(nil), do: nil

  defp origin!(origin) do
    Enum.find(Submission.origins(), &(&1 == origin or Atom.to_string(&1) == origin)) ||
      Context.fail!(:invalid_input, "origin is #{Enum.join(Submission.origins(), ", ")}")
  end
end
