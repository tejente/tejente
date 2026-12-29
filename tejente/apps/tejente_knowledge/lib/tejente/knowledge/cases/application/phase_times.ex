defmodule Tejente.Knowledge.Cases.Application.PhaseTimes do
  @moduledoc """
  workflow phase-times (WF79–WF85, ADR-082): where the cases of one workflow lose their time, by phase, with no
  person, case or work in the answer. `cmd`: `id` or `area`, one of them, and optionally `since`, `until`
  (ISO 8601, the last 90 days unless given) and `version`.

  Only the cases of areas the actor sees are read, filtered by the store, and their works in one read, so the
  number of reads does not grow with the cases. Beyond 2,000 cases (`opts[:max_cases]`),
  every open one among them, it is refused.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.PhaseFigures
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Application.Support, as: Workflows

  @max_cases 2_000
  @default_days 90

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> phase_times(d, actor_id, cmd, opts) end)

  defp phase_times(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    now = Context.now(d)
    period = period!(cmd, now)
    {workflow, versions} = workflow!(d, actor, cmd[:id], cmd[:area])
    approved = Enum.filter(versions, &(&1.state == :approved))
    version = version!(workflow, approved, cmd[:version])
    areas = Support.areas!(d, actor, nil)
    cases = cases!(d, workflow, areas, version, period, Map.get(opts, :max_cases, @max_cases))

    figures =
      PhaseFigures.figures(cases, works(d, cases, areas), approved, Map.put(period, :now, now))

    %{workflow_id: workflow.id, area: workflow.area, period: period, version: version}
    |> Map.merge(figures)
    |> Context.compact()
  end

  defp workflow!(d, actor, id, nil) when is_binary(id),
    do: Workflows.visible!(d, actor, id, d.scope)

  defp workflow!(d, actor, nil, area) when is_binary(area), do: Workflows.of_area!(d, actor, area)

  defp workflow!(_d, _actor, _id, _area),
    do: Context.fail!(:invalid_input, "phase-times takes id or area, one of them")

  # only an approved one: what waits is not for everybody to know
  defp version!(_workflow, _approved, nil), do: nil

  defp version!(workflow, approved, number) do
    if Enum.any?(approved, &(&1.number === number)),
      do: number,
      else:
        Context.fail!(
          :invalid_input,
          "Workflow #{workflow.id} has no approved version with that number"
        )
  end

  defp period!(cmd, now) do
    until = instant!(cmd[:until], "until") || now
    since = instant!(cmd[:since], "since") || default_since(until)

    if DateTime.compare(since, until) == :gt,
      do: Context.fail!(:invalid_input, "since is after until")

    %{since: since, until: until}
  end

  defp default_since(until) do
    since = DateTime.add(until, -@default_days, :day)
    if since.year < 1, do: ~U[0001-01-01 00:00:00Z], else: since
  end

  defp instant!(nil, _field), do: nil

  defp instant!(%DateTime{year: year} = at, _field) when year in 1..9999, do: at

  defp instant!(text, field) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, %DateTime{year: year} = at, _offset} when year in 1..9999 -> at
      _ -> not_an_instant!(field)
    end
  end

  defp instant!(_other, field), do: not_an_instant!(field)

  defp not_an_instant!(field),
    do:
      Context.fail!(
        :invalid_input,
        "#{field} must be an ISO 8601 date-time such as 2027-03-31T00:00:00Z"
      )

  # one more than the limit is asked, to know that there are more without reading them all
  defp cases!(d, workflow, areas, version, period, max) do
    found =
      d.cases.list(d.scope, %{
        areas: areas,
        workflow_id: workflow.id,
        version: version,
        period: period,
        limit: max + 1
      })

    if length(found) > max,
      do:
        Context.fail!(
          :invalid_input,
          "More than #{max} cases to read, and every open case counts, whatever the period: " <>
            "ask for a shorter period or one version"
        ),
      else: found
  end

  # the works of every step in one read; one of an area the actor does not see counts as gone
  defp works(d, cases, areas) do
    ids = for c <- cases, step <- c.steps, id = Map.get(step, :work_id), is_binary(id), do: id
    visible = MapSet.new(areas)

    for work <- d.work.get_many(d.scope, ids),
        MapSet.member?(visible, work.area),
        into: %{},
        do: {work.id, work}
  end
end
