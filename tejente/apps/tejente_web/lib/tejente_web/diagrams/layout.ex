defmodule TejenteWeb.Diagrams.Layout do
  @moduledoc """
  Which lines join the phases of a workflow (ADR-090), pure. Phases go one below the other in the order of
  the template, and the row after the last one is the end. What leads to the row below runs along the
  thread; a jump, a return and a blocked exit go through a lane at the side; a blocked handoff is a stub.
  """

  @doc """
  `%{thread, side, handoffs}`, with rows by position. `thread`: `%{from, answers}`. `side`:
  `%{from, to, kind: :advance | :blocked, answers}`. `handoffs`: `%{from, to}`, `to` as the template says it.
  """
  def edges(phases) do
    rows = phases |> Enum.with_index() |> Map.new(fn {p, i} -> {p.name, i} end)
    last = length(phases)

    advances =
      phases |> Enum.with_index() |> Enum.flat_map(fn {p, i} -> advance(p, i, rows, last) end)

    {thread, jumps} = Enum.split_with(advances, &(&1.to == &1.from + 1))

    blocked =
      for {%{blocked_exit: exit}, i} <- Enum.with_index(phases), is_binary(exit) do
        %{from: i, to: rows[exit], kind: :blocked, answers: []}
      end

    handoffs =
      for {%{blocked_handoff: %{} = to}, i} <- Enum.with_index(phases), do: %{from: i, to: to}

    %{
      thread: Enum.map(thread, &Map.take(&1, [:from, :answers])),
      side: Enum.map(jumps, &Map.put(&1, :kind, :advance)) ++ blocked,
      handoffs: handoffs
    }
  end

  # both answers to the same place are one line
  defp advance(%{branches: branches}, from, rows, last) when is_list(branches) do
    branches
    |> Enum.map(&{if(&1[:to], do: rows[&1.to], else: last), &1.answer})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {to, answers} -> %{from: from, to: to, answers: Enum.sort(answers, :desc)} end)
  end

  defp advance(phase, from, rows, last),
    do: [%{from: from, to: if(phase[:next], do: rows[phase.next], else: last), answers: []}]

  @doc """
  A lane for each span `{top, bottom}`, in the same order: two that touch never share one, and the
  shortest take the lanes nearest to the phases.
  """
  def lanes(spans) do
    {lanes, _taken} =
      spans
      |> Enum.with_index()
      |> Enum.sort_by(fn {{top, bottom}, i} -> {bottom - top, top, i} end)
      |> Enum.map_reduce([], fn {{top, bottom}, i}, taken ->
        lane = free(taken, top, bottom, 0)
        {{i, lane}, [{lane, top, bottom} | taken]}
      end)

    lanes |> Enum.sort() |> Enum.map(&elem(&1, 1))
  end

  defp free(taken, top, bottom, lane) do
    if Enum.any?(taken, fn {l, t, b} -> l == lane and top <= b and t <= bottom end),
      do: free(taken, top, bottom, lane + 1),
      else: lane
  end
end
