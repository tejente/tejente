defmodule Tejente.Knowledge.Cases.Domain.PhaseTiming do
  @moduledoc """
  The times of one visit of a phase (WF80), from its step, its work and its case. Pure.

  `category` is `:done` or `:blocked` (the visit finished), `:rejected`, `:obsolete`, `:cancelled` (the case
  was cancelled on it), `:open` or `:unreadable`, when the step does not say how or when it ended. `seconds`
  runs from the opening of the step to its end, or to `now` while open, and is never negative.

  `split` shares out those seconds among `waiting`, `in_progress` and `blocked`, which add up to them; it is
  `:untaken` for a work never moved to `in_progress`, and `:unknown` when the work is gone or its history does
  not lead to its state: nothing is guessed.

  Closing a phase work reads the clock for the work and again for the step of its case, so the move into a
  closed state is a little before the end of the visit, maybe in the second before it: it counts as happening
  at the end. More than a minute apart, they are not one closing, and the split is `:unknown`. A visit opens
  with the instant its work is created with, and the entries of the case are written while the step is open,
  so neither has that gap.
  """
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Work.Domain.Work

  @buckets %{open: :waiting, in_progress: :in_progress, blocked: :blocked}
  # how far apart, in microseconds, the two instants of one closing may be
  @closing_slack 60_000_000

  @doc "The visit of every step of `c`, in one pass, with the `works` by id (a work may be gone)."
  @spec visits(Case.t(), %{optional(String.t()) => Work.t() | nil}, DateTime.t()) :: [map()]
  def visits(%Case{steps: steps} = c, works, now), do: walk(c, steps, works, now)

  defp walk(_c, [], _works, _now), do: []

  defp walk(c, [step | rest], works, now),
    do: [
      visit(c, step, rest == [], works[Map.get(step, :work_id)], now)
      | walk(c, rest, works, now)
    ]

  defp visit(c, step, last?, work, now) do
    {category, ended_at} = ended(c, step, last?)
    until = if category == :open, do: now, else: ended_at
    seconds = if category != :unreadable, do: elapsed(step.opened_at, until)
    moves = moves(work)

    %{
      phase: Map.get(step, :phase),
      visit: Map.get(step, :visit) || 1,
      category: category,
      ended_at: ended_at,
      seconds: seconds,
      split: split(work, moves, step, until, seconds),
      blocked?: blocked?(c, step, work, moves, {step.opened_at, until || now}),
      late?: late?(c, step, work, {step.opened_at, until || now}, now)
    }
  end

  # how the visit stands and when it ended (nil while open or when the step does not say)
  defp ended(c, %{opened_at: %DateTime{} = opened} = step, last?) do
    case Map.get(step, :closed_at) do
      %DateTime{} = closed ->
        outcome = Map.get(step, :outcome)

        if outcome in [:done, :blocked, :rejected, :obsolete] and not before?(closed, opened),
          do: {outcome, closed},
          else: {:unreadable, closed}

      _ ->
        unclosed(c, opened, last?)
    end
  end

  defp ended(_c, step, _last?), do: {:unreadable, Map.get(step, :closed_at)}

  defp unclosed(%{state: :open}, _opened, true), do: {:open, nil}

  defp unclosed(%{state: :cancelled, ended_at: %DateTime{} = at}, opened, true),
    do: {if(before?(at, opened), do: :unreadable, else: :cancelled), at}

  defp unclosed(_c, _opened, _last?), do: {:unreadable, nil}

  defp before?(a, b), do: DateTime.compare(a, b) == :lt

  defp elapsed(from, to), do: max(DateTime.diff(to, from, :second), 0)

  # the changes of state of the work, in time order (equal instants as written); nil if one cannot be read
  defp moves(%Work{history: history}) when is_list(history) do
    moves = Enum.filter(history, &match?(%{kind: :state}, &1))

    if Enum.all?(moves, &match?(%{at: %DateTime{}, detail: %{from: _, to: _}}, &1)),
      do: Enum.sort_by(moves, & &1.at, DateTime)
  end

  defp moves(_work), do: nil

  # the work begins `open`; every change has to start where the one before ended and lead to where it is
  defp split(_work, nil, _step, _until, _seconds), do: :unknown
  defp split(_work, _moves, _step, _until, nil), do: :unknown

  defp split(work, moves, step, until, seconds) do
    start = {:open, 0, %{waiting: 0, in_progress: 0, blocked: 0}}

    walked =
      Enum.reduce_while(moves, start, fn
        %{at: at, detail: %{from: state, to: to}}, {state, passed, sums} ->
          case offset(to, at, step.opened_at, until, seconds) do
            nil -> {:halt, :unknown}
            offset -> {:cont, {to, offset, add(sums, state, offset - passed)}}
          end

        _broken, _acc ->
          {:halt, :unknown}
      end)

    case walked do
      {state, passed, sums} when state == work.state ->
        if Enum.any?(moves, &(&1.detail.to == :in_progress)),
          do: add(sums, state, seconds - passed),
          else: :untaken

      _ ->
        :unknown
    end
  end

  # where in the visit a change happened; nil for a closing that is not the one that ended it
  defp offset(to, at, opened_at, _until, seconds) when is_map_key(@buckets, to),
    do: min(elapsed(opened_at, at), seconds)

  defp offset(_closed, at, _opened_at, until, seconds) do
    if abs(DateTime.diff(until, at, :microsecond)) <= @closing_slack, do: seconds
  end

  defp add(sums, _state, 0), do: sums

  defp add(sums, state, seconds),
    do: Map.update!(sums, Map.fetch!(@buckets, state), &(&1 + seconds))

  # the step and the work of the visit say it; the case, by name, only when the work cannot
  defp blocked?(c, step, work, moves, window) do
    Map.get(step, :outcome) == :blocked or
      Enum.any?(moves || [], &(&1.detail.to == :blocked)) or
      ((is_nil(work) or is_nil(moves)) and noted?(c, :blocked, step, window))
  end

  defp late?(c, step, nil, window, _now), do: noted?(c, :late, step, window)
  defp late?(_c, _step, work, _window, now), do: Work.was_late?(work, now)

  # an entry of the case about this phase, under its name or one it had, while the visit lasted
  defp noted?(c, kind, %{opened_at: %DateTime{} = from} = step, {_, %DateTime{} = to}) do
    names = [step.phase | Map.get(step, :was, [])]

    Enum.any?(c.history, fn
      %{kind: ^kind, at: %DateTime{} = at, detail: %{phase: phase}} ->
        phase in names and not before?(at, from) and not before?(to, at)

      _ ->
        false
    end)
  end

  defp noted?(_c, _kind, _step, _window), do: false
end
