defmodule Tejente.Knowledge.Test.FlakyGraph do
  @moduledoc """
  The in-memory graph whose `fail_on`-th `walk` raises, standing for a
  graph that fails halfway. Arm it in the test process: `arm(2)` fails the second
  walk. The counter lives in the process dictionary of the test.
  """
  alias Tejente.Knowledge.Test.InMemory.Graph

  def arm(fail_on), do: Process.put({__MODULE__, :plan}, {0, fail_on})

  def walk(r, start, o) do
    {calls, fail_on} = Process.get({__MODULE__, :plan}, {0, nil})
    Process.put({__MODULE__, :plan}, {calls + 1, fail_on})
    if calls + 1 == fail_on, do: raise("graph down"), else: Graph.walk(r, start, o)
  end

  defdelegate walk_each(r, starts, o), to: Graph
  defdelegate exists?(r, edge), to: Graph
  defdelegate add(tx, edge), to: Graph
  defdelegate in_degrees(r, nodes), to: Graph
  defdelegate frontier(r, nodes, direction, types), to: Graph
  defdelegate area_link_counts(r, types), to: Graph
  defdelegate group_link_counts(r, areas, by), to: Graph
  defdelegate repoint(tx, from, to), to: Graph
  defdelegate has_path?(r, from, to, types), to: Graph
end
