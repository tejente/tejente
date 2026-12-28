defmodule Tejente.Knowledge.Cases.Domain.PhaseFigures do
  @moduledoc """
  The figures of a set of cases by phase (WF81–WF83), with no person, case or work in them. Pure.

  A visit belongs to the period by when it ended and a case by when it ended, both bounds included; what is
  open counts whatever the period. A percentile is the nearest rank: of the `n` values in ascending order,
  the one at position `⌈p·n/100⌉`, so it is always one of the times seen; the median is the 50th.
  """
  alias Tejente.Knowledge.Cases.Domain.{Case, PhaseTiming}

  @median_from 5
  @p90_from 10
  @finished [:done, :blocked]

  @doc """
  `works` by id, `versions` the approved ones of the workflow and `period` `%{since, until, now}`. Returns
  `%{versions, cases, phases, notices}`.
  """
  @spec figures([Case.t()], map(), [struct()], map()) :: map()
  def figures(cases, works, versions, period) do
    seen = Enum.map(cases, &seen(&1, works, period))
    visits = Enum.flat_map(seen, & &1.visits)
    used = seen |> Enum.filter(& &1.counts?) |> Enum.map(& &1.case.version) |> Enum.uniq()

    %{
      versions: Enum.sort(used),
      cases: case_figures(seen),
      phases: phase_figures(visits, versions),
      notices: notices(Enum.sort(used))
    }
  end

  defp seen(c, works, period) do
    visits =
      for {_step, i} <- Enum.with_index(c.steps),
          step = Enum.at(c.steps, i),
          is_binary(Map.get(step, :phase)),
          v = PhaseTiming.visit(c, i, works[Map.get(step, :work_id)], period.now),
          v.category == :open or is_nil(v.ended_at) or within?(v.ended_at, period),
          do: v

    ended = ended(c, period)

    %{
      case: c,
      visits: visits,
      ended: ended,
      counts?: visits != [] or ended != nil or c.state == :open
    }
  end

  defp within?(%DateTime{} = at, %{since: since, until: until}),
    do: DateTime.compare(at, since) != :lt and DateTime.compare(at, until) != :gt

  # how a case that ended counts: `{:done, seconds | nil}`, `:cancelled`, `:unreadable` or nil for none
  defp ended(%{state: :open}, _period), do: nil

  defp ended(%{ended_at: %DateTime{} = at} = c, period) do
    cond do
      not within?(at, period) -> nil
      c.state == :cancelled -> :cancelled
      true -> {:done, length_of(c.created_at, at)}
    end
  end

  defp ended(_c, _period), do: :unreadable

  defp length_of(%DateTime{} = from, to) do
    if DateTime.compare(to, from) != :lt, do: DateTime.diff(to, from, :second)
  end

  defp length_of(_from, _to), do: nil

  defp case_figures(seen) do
    open = for %{case: %{state: :open} = c} <- seen, do: c
    done = for %{ended: {:done, seconds}} <- seen, do: seconds
    times = Enum.reject(done, &is_nil/1)
    unreadable = Enum.count(seen, &(&1.ended == :unreadable)) + length(done) - length(times)

    %{
      done: length(done),
      cancelled: Enum.count(seen, &(&1.ended == :cancelled)),
      open: length(open),
      stuck: Enum.count(open, &match?({:ok, _, _}, Case.stuck_phase(&1)))
    }
    |> put_unless_zero(:unreadable, unreadable)
    |> put_times(times, "ended cases")
  end

  # ── by phase ────────────────────────────────────────────────────────────────

  defp phase_figures(visits, versions) do
    by_phase = Enum.group_by(visits, & &1.phase)
    newest = Enum.sort_by(versions, & &1.number, :desc)
    approved = names(List.first(newest))

    # gone ones by the newest version that had them; a name of no approved version, last
    gone =
      (Enum.flat_map(newest, &names/1) ++ Enum.sort(Map.keys(by_phase)))
      |> Enum.uniq()
      |> Kernel.--(approved)
      |> Enum.filter(&Map.has_key?(by_phase, &1))

    Enum.map(approved, &one_phase(&1, Map.get(by_phase, &1, []))) ++
      Enum.map(gone, &Map.put(one_phase(&1, Map.fetch!(by_phase, &1)), :gone, true))
  end

  defp names(nil), do: []
  defp names(version), do: Enum.map(version.phases, & &1.name)

  defp one_phase(name, visits) do
    by = Enum.group_by(visits, & &1.category)
    finished = Enum.flat_map(@finished, &Map.get(by, &1, []))
    splits = for %{split: %{} = split} <- finished, do: split
    open = by |> Map.get(:open, []) |> Enum.map(& &1.seconds)
    unknown = Enum.count(finished, &(&1.split == :unknown))

    %{
      phase: name,
      visits: length(finished),
      again: Enum.count(finished, &(&1.visit > 1)),
      blocked: Enum.count(finished, & &1.blocked?),
      late: Enum.count(finished, & &1.late?),
      taken: length(splits),
      untaken: Enum.count(finished, &(&1.split == :untaken)),
      unknown: unknown,
      open: open_figures(open),
      rejected: length(Map.get(by, :rejected, [])),
      obsolete: length(Map.get(by, :obsolete, [])),
      cancelled: length(Map.get(by, :cancelled, []))
    }
    |> put_unless_zero(:unreadable, length(Map.get(by, :unreadable, [])))
    |> put_times(Enum.map(finished, & &1.seconds), "visits")
    |> put_splits(splits)
    |> note_unknown(unknown)
  end

  defp open_figures([]), do: %{count: 0}

  defp open_figures(ages),
    do: %{count: length(ages), median_seconds: percentile(ages, 50), oldest_seconds: Enum.max(ages)}

  # ── the minimums ────────────────────────────────────────────────────────────

  defp put_times(map, [], _what), do: map

  defp put_times(map, times, what) do
    n = length(times)

    map =
      if n >= @median_from,
        do: Map.put(map, :median_seconds, percentile(times, 50)),
        else: note(map, "No median: the median needs #{@median_from} #{what}, there are #{n}.")

    if n >= @p90_from,
      do: Map.put(map, :p90_seconds, percentile(times, 90)),
      else:
        note(
          map,
          "No 90th percentile: the 90th percentile needs #{@p90_from} #{what}, there are #{n}."
        )
  end

  defp put_splits(map, splits) when length(splits) >= @median_from do
    Enum.reduce([:waiting, :in_progress, :blocked], map, fn state, map ->
      median = splits |> Enum.map(& &1[state]) |> percentile(50)
      Map.put(map, :"#{state}_median_seconds", median)
    end)
  end

  defp put_splits(%{visits: visits} = map, splits) when visits >= @median_from,
    do:
      note(
        map,
        "No median by state: it needs #{@median_from} visits whose work was taken, " <>
          "there are #{length(splits)}."
      )

  defp put_splits(map, _splits), do: map

  defp note_unknown(map, 0), do: map

  defp note_unknown(map, n),
    do:
      note(
        map,
        "#{n} #{if n == 1, do: "visit", else: "visits"} not split by state: " <>
          "the work or its history does not tell it."
      )

  defp note(map, text), do: Map.update(map, :notices, [text], &(&1 ++ [text]))

  defp put_unless_zero(map, _key, 0), do: map
  defp put_unless_zero(map, key, n), do: Map.put(map, key, n)

  defp percentile(values, p) do
    sorted = Enum.sort(values)
    Enum.at(sorted, div(p * length(sorted) + 99, 100) - 1)
  end

  defp notices(versions) do
    mixed =
      if length(versions) > 1,
        do: [
          "Cases of versions #{Enum.join(versions, ", ")} are mixed: phases are grouped by name."
        ],
        else: []

    ["Times are in seconds of calendar time: nights and weekends count."] ++ mixed
  end
end
