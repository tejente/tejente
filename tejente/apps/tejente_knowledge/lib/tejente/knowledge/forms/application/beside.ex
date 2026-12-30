defmodule Tejente.Knowledge.Forms.Application.Beside do
  @moduledoc """
  The data of a submission beside the case it opened and its works (FM47-FM50), and the one place that says
  who may read it: who decides in the area, and whoever has a work of that case while that work is open (an
  assignee, or a holder of the role of its phase). Only the works of the phases count, never one hung from
  the case. It is asked at each read, so a work closed or given to another takes the right with it.

  Nothing is copied: what is shown is read from the submission, marked as data from outside. Who sees the
  case without the right is told that it came by a form, and of an open link that nobody was identified:
  the name of the link is only for who has the right (FM71).

  `run/3`: `cmd` `case_id`, for a screen; `{:ok, nil}` for a case no form opened.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map() | nil} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> read(d, actor_id, cmd[:case_id]) end) end)

  defp read(d, actor_id, case_id) do
    actor = Context.resolve!(d, actor_id)

    with true <- Support.askable?(case_id),
         %{area: area} <- d.cases.get(d.scope, case_id),
         true <- Support.sees?(d, actor, area) do
      of_case(d, actor, case_id)
    else
      _ -> Context.fail!(:not_found, "Case #{case_id_shown(case_id)} not found")
    end
  end

  defp case_id_shown(id), do: if(Support.askable?(id), do: id, else: "?")

  @doc "What goes beside a case `actor` sees: nil when no form opened it."
  def of_case(%Deps{} = d, actor, case_id) do
    case d.forms.submission_of_case(d.scope, case_id) do
      nil -> nil
      sent -> if may?(d, actor, sent, d.scope), do: shown(d, sent), else: came(sent)
    end
  end

  # who sees the case is told that nobody was identified: nothing of what was sent, nor by which link
  defp came(%{origin: :link}),
    do: %{came_by_form: true, origin_note: Support.unnamed_origin_note()}

  defp came(_sent), do: %{came_by_form: true}

  @doc "A submission and its form for who may read it; who sees the area without the right is refused."
  def readable!(%Deps{} = d, actor, id, reader) do
    {sent, form} = Support.sent_seen!(d, actor, id, reader)

    if not may?(d, actor, sent, reader),
      do:
        Context.fail!(
          :forbidden,
          "Only who decides in area #{form.area} and who has an open work of its case reads it"
        )

    {sent, form}
  end

  defp may?(d, actor, sent, reader),
    do:
      Support.sees?(d, actor, sent.area) and
        (Support.decides?(d, actor, sent.area) or has_work?(d, actor, sent.case_id, reader))

  defp has_work?(_d, _actor, nil, _reader), do: false

  defp has_work?(d, actor, case_id, reader) do
    case d.cases.get(reader, case_id) do
      nil ->
        false

      c ->
        reader
        |> d.work.get_many(Enum.map(c.steps, & &1.work_id))
        |> Enum.any?(&mine?(&1, actor, case_id))
    end
  end

  defp mine?(%Work{case_id: case_id} = work, actor, case_id),
    do:
      Work.open?(work) and
        (Work.assignee?(work, actor.id) or (work.role != nil and work.role in actor.roles))

  defp mine?(_work, _actor, _case_id), do: false

  # the highlighted fields of the version it came with, in the order the destination says
  defp shown(d, sent) do
    version = d.forms.get_version(d.scope, sent.form_id, sent.version)
    highlights = (version.destination && version.destination.highlights) || []

    base = %{
      came_by_form: true,
      form_id: sent.form_id,
      submission_id: sent.id,
      state: sent.state,
      notice: Support.outside_notice()
    }

    base = Map.merge(named(sent), base)

    case values(version, sent, highlights) do
      [] -> base
      fields -> Map.put(base, :fields, typed(version, fields))
    end
  end

  # and who may read it, by which link
  defp named(%{origin: :link} = sent),
    do: %{origin_note: Support.origin_note(sent), link_name: sent.link_name}

  defp named(_sent), do: %{}

  # the screens write a date as the language does, so a date says that it is one; the value stays as kept
  defp typed(version, fields) do
    dates = for f <- version.fields, f.type == :date, into: MapSet.new(), do: f.key
    Enum.map(fields, &if(&1.key in dates, do: Map.put(&1, :type, :date), else: &1))
  end

  @doc "The fields `keys` of the submission with a value, as `%{key, label, value}`."
  def values(version, %{data: data}, keys) do
    by_key = Map.new(version.fields, &{&1.key, &1})

    for key <- keys, field = by_key[key], data != nil, Map.has_key?(data, key) do
      %{key: key, label: field.label, value: data[key]}
    end
  end
end
