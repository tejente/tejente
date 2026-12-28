defmodule Tejente.Knowledge.Skills.Domain.LineDiff do
  @moduledoc """
  The shortest way from some lines to others (Myers), with a bound on the work (SK41). Pure.

  `List.myers_difference` has no bound, and its cost grows with the square of the differences.
  """

  # beyond this many lines added or removed the two texts are not compared
  @max_differences 2000

  @type op :: :eq | :del | :ins

  @doc "`{:ok, ops, budget_left}`, or `{:too_many, budget_left}` past the bound or the budget."
  @spec diff([term()], [term()], integer()) ::
          {:ok, [op()], integer()} | {:too_many, integer()}
  def diff(a, b, budget) do
    {head, a, b} = common(a, b, 0)
    {tail, ra, rb} = common(Enum.reverse(a), Enum.reverse(b), 0)
    {a, b} = {Enum.reverse(ra), Enum.reverse(rb)}

    case middle(a, b, budget) do
      {:ok, ops, left} -> {:ok, equal(head) ++ ops ++ equal(tail), left}
      too_many -> too_many
    end
  end

  defp common([x | a], [x | b], n), do: common(a, b, n + 1)
  defp common(a, b, n), do: {n, a, b}

  defp equal(n), do: List.duplicate(:eq, n)

  defp middle([], b, budget), do: {:ok, Enum.map(b, fn _ -> :ins end), budget}
  defp middle(a, [], budget), do: {:ok, Enum.map(a, fn _ -> :del end), budget}

  defp middle(a, b, budget) do
    n = length(a)
    m = length(b)

    # what one side has and the other lacks is a difference whatever the order
    if n + m - 2 * shared(a, b) > @max_differences,
      do: {:too_many, budget},
      else: search(List.to_tuple(a), List.to_tuple(b), n, m, 0, [], budget)
  end

  defp shared(a, b) do
    others = Enum.frequencies(b)

    a
    |> Enum.frequencies()
    |> Enum.reduce(0, fn {line, n}, sum -> sum + min(n, Map.get(others, line, 0)) end)
  end

  # one round per number of differences; `trace` keeps the furthest x of each diagonal of each round
  defp search(_a, _b, _n, _m, d, _trace, budget) when d > @max_differences or budget < 0,
    do: {:too_many, budget}

  defp search(a, b, n, m, d, trace, budget) do
    case round_of(a, b, n, m, d, List.first(trace), 0, [], budget) do
      {:found, left} -> {:ok, back(trace, d, n, m, []), left}
      {:on, row, left} -> search(a, b, n, m, d + 1, [row | trace], left)
    end
  end

  defp round_of(_a, _b, _n, _m, d, _prev, i, row, budget) when i > d,
    do: {:on, row |> Enum.reverse() |> List.to_tuple(), budget}

  defp round_of(a, b, n, m, d, prev, i, row, budget) do
    k = 2 * i - d

    from =
      cond do
        d == 0 -> 0
        down?(prev, d, i) -> elem(prev, i)
        true -> elem(prev, i - 1) + 1
      end

    x = snake(a, b, n, m, from, from - k)
    budget = budget - 1 - (x - from)

    if x >= n and x - k >= m,
      do: {:found, budget},
      else: round_of(a, b, n, m, d, prev, i + 1, [x | row], budget)
  end

  defp down?(prev, d, i), do: i == 0 or (i != d and elem(prev, i - 1) < elem(prev, i))

  defp snake(a, b, n, m, x, y) do
    if x < n and y < m and elem(a, x) == elem(b, y),
      do: snake(a, b, n, m, x + 1, y + 1),
      else: x
  end

  defp back([], 0, x, _y, ops), do: equal(x) ++ ops

  defp back([prev | trace], d, x, y, ops) do
    k = x - y
    i = div(k + d, 2)

    {px, pk, mx, op} =
      if down?(prev, d, i) do
        px = elem(prev, i)
        {px, k + 1, px, :ins}
      else
        px = elem(prev, i - 1)
        {px, k - 1, px + 1, :del}
      end

    back(trace, d - 1, px, px - pk, [op | equal(x - mx) ++ ops])
  end
end
