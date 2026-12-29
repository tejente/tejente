defmodule Tejente.Knowledge.Work.Domain.Dependencies do
  @moduledoc """
  What the dependencies of a work say (SPRINT-144), pure. `rows` are the `Dependency` of one work and
  `targets` the works they name that exist, by id: one that is not there holds nothing back.
  """
  alias Tejente.Knowledge.Work.Domain.Work

  @max 20
  @hidden "a work you cannot see"

  @doc "The most dependencies of a work that who declares them sees."
  def max, do: @max

  @doc "The dependencies that are not taken off."
  def live(rows), do: Enum.reject(rows, & &1.removed_at)

  @doc "The dependencies whose work is not done."
  def pending(rows, targets),
    do:
      rows
      |> live()
      |> Enum.filter(&match?(%Work{state: s} when s != :done, targets[&1.depends_on]))

  @doc "Whether the work waits: `open` with some dependency not done. It is never a state."
  def waiting?(%Work{state: :open}, rows, targets), do: pending(rows, targets) != []
  def waiting?(%Work{}, _rows, _targets), do: false

  @doc "The dependencies whose work ended without being done."
  def stuck(rows, targets),
    do:
      rows
      |> live()
      |> Enum.filter(
        &match?(%Work{state: s} when s in [:rejected, :obsolete], targets[&1.depends_on])
      )

  @doc """
  The path of the circle that making `work_id` depend on `targets` would close, `[work_id, …, work_id]`, or
  nil. `edges` are `{work, depends_on}`. A path through what `seen?` accepts is preferred, so that nothing
  hidden is mentioned when it does not need to be.
  """
  def circle(work_id, targets, edges, seen?) do
    next = Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))

    search(next, targets, work_id, &(&1 == work_id or seen?.(&1))) ||
      search(next, targets, work_id, fn _ -> true end)
  end

  defp search(next, targets, goal, allow?) do
    starts = targets |> Enum.filter(allow?) |> Enum.uniq()
    walk(Enum.map(starts, &[&1]), next, goal, allow?, MapSet.new(starts))
  end

  # breadth first: the shortest of the paths, each kept reversed
  defp walk([], _next, _goal, _allow?, _visited), do: nil

  defp walk(paths, next, goal, allow?, visited) do
    case Enum.find(paths, &(hd(&1) == goal)) do
      nil ->
        {longer, visited} =
          Enum.flat_map_reduce(paths, visited, &onward(&1, &2, next, allow?))

        walk(longer, next, goal, allow?, visited)

      path ->
        [goal | Enum.reverse(path)]
    end
  end

  # the paths one step longer than `path`, through what no other path reached
  defp onward([last | _] = path, visited, next, allow?) do
    ids =
      for id <- Map.get(next, last, []), allow?.(id), id not in visited, uniq: true, do: id

    {Enum.map(ids, &[&1 | path]), Enum.into(ids, visited)}
  end

  @doc """
  The path in words: `label` names a work, or answers nil for one the caller does not see. A stretch of
  those is said once, so that it tells no number.
  """
  def path_text(path, label) do
    path
    |> Enum.map(&(label.(&1) || @hidden))
    |> Enum.chunk_by(&(&1 == @hidden))
    |> Enum.flat_map(fn
      [@hidden | _] -> [@hidden]
      seen -> seen
    end)
    |> Enum.join(" -> ")
  end
end
