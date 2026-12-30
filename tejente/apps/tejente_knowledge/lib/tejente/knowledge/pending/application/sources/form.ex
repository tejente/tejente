defmodule Tejente.Knowledge.Pending.Application.Sources.Form do
  @moduledoc """
  FM21 (ADR-150): the submissions of the forms that wait in the areas the actor decides in. One item per
  form with how many and since when, however many there are; it never holds what was sent.
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Shared.Application.Context

  @impl true
  def type, do: :form

  @impl true
  def permission, do: "knowledge.work.read"

  @impl true
  def events,
    do: ~w(FormSubmitted SubmissionProcessed SubmissionSpam SubmissionDeleted FormPublished)

  @impl true
  def items(d, q, only) do
    for waiting <- waiting(d, Query.deciding(d, q, "approve"), only),
        Context.can_see_area?(d, q.actor, waiting.area) do
      %Item{
        type: :form,
        id: waiting.form_id,
        area: waiting.area,
        since: waiting.since,
        urgency: :normal,
        raw: waiting.count
      }
    end
  end

  defp waiting(_d, [], _only), do: []
  defp waiting(d, areas, :all), do: d.forms.waiting(d.scope, %{areas: areas})

  defp waiting(d, areas, items),
    do: d.forms.waiting(d.scope, %{areas: areas, ids: Enum.map(items, & &1.id)})

  @impl true
  def present(_d, _q, []), do: []

  def present(d, _q, items) do
    # the names of the forms of the page, in one read
    names =
      d.scope
      |> d.forms.list(%{ids: Enum.map(items, & &1.id)})
      |> Map.new(&{&1.id, &1.name})

    for %{id: id, raw: count} = item <- items do
      name = names[id]
      sent = if count == 1, do: "1 submission", else: "#{count} submissions"

      %{
        item
        | summary: PendingSource.line("#{sent} waiting in the form #{name}"),
          view: %{label: :form, text: name, count: count, open: {:area, item.area}},
          closes_with:
            PendingSource.closes("form", "submissions", %{"id" => id}, [], %{
              other_actions: ["submission-process", "submission-spam", "submission-delete"]
            })
      }
    end
  end
end
