defmodule Tejente.Knowledge.Graph.Domain.Paths do
  @moduledoc """
  The simple paths between two nodes of some directed links (MG6), shortest first and, among those
  as short, in the order of their nodes. A lazy stream: taking three costs three, not every path.
  """

  @type link :: {String.t(), String.t()}

  @doc "The paths from `from` to `to` of at most `length` links, each as its nodes."
  @spec shortest(Enumerable.t(link()), String.t(), String.t(), pos_integer()) :: Enumerable.t()
  def shortest(links, from, to, length), do: search(links, from, to, length, nil)

  @doc "As `shortest/4`, only the paths through one of `marked`."
  @spec through(Enumerable.t(link()), String.t(), String.t(), pos_integer(), MapSet.t()) ::
          Enumerable.t()
  def through(links, from, to, length, marked), do: search(links, from, to, length, marked)

  defp search(links, from, to, length, marked) do
    out = adjacency(links, fn {a, b} -> {a, b} end)
    into = adjacency(links, fn {a, b} -> {b, a} end)
    left = distances(into, %{0 => [to]}, length)

    # the links still needed by a walk that has to pass through a marked node first
    needed =
      marked &&
        distances(into, marked |> Enum.filter(&left[&1]) |> Enum.group_by(&left[&1]), length)

    graph = %{out: out, to: to, left: left, needed: needed, marked: marked}

    Stream.flat_map(1..length//1, fn exact ->
      walk(graph, from, exact, MapSet.new([from]), passed?(graph, from, false))
    end)
  end

  defp adjacency(links, turn) do
    links
    |> Enum.map(turn)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {node, next} -> {node, next |> Enum.uniq() |> Enum.sort()} end)
  end

  # `node => the fewest links to a goal`: `seeds` are the nodes that start at each distance.
  defp distances(into, seeds, length) do
    {found, _last} =
      Enum.reduce(0..length, {%{}, []}, fn distance, {found, last} ->
        reached =
          (Map.get(seeds, distance, []) ++ Enum.flat_map(last, &Map.get(into, &1, [])))
          |> Enum.uniq()
          |> Enum.reject(&Map.has_key?(found, &1))

        {Enum.into(reached, found, &{&1, distance}), reached}
      end)

    found
  end

  defp passed?(%{marked: nil}, _node, _passed), do: true
  defp passed?(%{marked: marked}, node, passed), do: passed or MapSet.member?(marked, node)

  defp walk(%{to: to}, to, 0, _seen, true), do: [[to]]
  defp walk(%{to: to}, node, exact, _seen, _passed) when exact == 0 or node == to, do: []

  defp walk(graph, node, exact, seen, passed) do
    graph.out
    |> Map.get(node, [])
    |> Stream.filter(&open?(graph, &1, exact - 1, seen, passed))
    |> Stream.flat_map(fn next ->
      graph
      |> walk(next, exact - 1, MapSet.put(seen, next), passed?(graph, next, passed))
      |> Stream.map(&[node | &1])
    end)
  end

  # whether `node` is new to the walk and can still end it in `left` links
  defp open?(graph, node, left, seen, passed) do
    needed = if passed, do: graph.left, else: graph.needed

    not MapSet.member?(seen, node) and Map.get(needed, node, left + 1) <= left
  end
end
