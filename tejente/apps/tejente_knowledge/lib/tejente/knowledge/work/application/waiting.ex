defmodule Tejente.Knowledge.Work.Application.Waiting do
  @moduledoc """
  Reads what works wait for (SPRINT-144), for many of them in two reads. Of a dependency whose work the reader
  does not see, only that there is one not done (`waiting_on_hidden`): no title, area, id or number (WK38).
  The works depended on are read without locks: they belong to other areas.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Domain.{Dependencies, Work}

  # of the dependents a work shows, after leaving out what the reader does not see
  @max_dependents 100

  @doc "`{rows by work, works depended on by id}` of the works `ids`."
  def load(%Deps{} = d, ids) do
    rows = d.dependencies.of_works(d.scope, ids)
    {Enum.group_by(rows, & &1.work_id), targets(d, rows)}
  end

  @doc "The works the rows depend on that exist, by id."
  def targets(%Deps{} = d, rows),
    do: works(d, Enum.map(rows, & &1.depends_on))

  @doc """
  `load/2` with light rows of the works depended on: enough to say whether a work waits and whether the
  reader sees what it waits for, without loading them.
  """
  def load_states(%Deps{} = d, ids) do
    rows = d.dependencies.of_works(d.scope, ids)
    wanted = rows |> Enum.map(& &1.depends_on) |> Enum.uniq()
    targets = Map.new(d.work.list_rows(d.scope, %{ids: wanted}), &{&1.id, &1})
    {Enum.group_by(rows, & &1.work_id), targets}
  end

  def works(%Deps{} = d, ids),
    do: d.scope |> d.work.get_many(Enum.uniq(ids)) |> Map.new(&{&1.id, &1})

  @doc "The dependencies of the work that are not done."
  def pending(%Deps{} = d, work_id, reader) do
    rows = d.dependencies.of_works(reader, [work_id])
    targets = targets(d, rows)
    for dep <- Dependencies.pending(rows, targets), do: {dep, targets[dep.depends_on]}
  end

  @doc "Whether the work waits for another."
  def waiting?(%Deps{} = d, %Work{state: :open} = work, reader),
    do: pending(d, work.id, reader) != []

  def waiting?(_d, _work, _reader), do: false

  @doc """
  Which of the `works` wait, as a set of ids, in two reads. A list of rows gives `load_states/2` as `load`.
  """
  def waiting_ids(d, works, load \\ &load/2)
  def waiting_ids(_d, [], _load), do: MapSet.new()

  def waiting_ids(%Deps{} = d, works, load) do
    open = Enum.filter(works, &(&1.state == :open))
    {rows, targets} = load.(d, Enum.map(open, & &1.id))

    for work <- open,
        Dependencies.waiting?(work, Map.get(rows, work.id, []), targets),
        into: MapSet.new(),
        do: work.id
  end

  @doc """
  What `actor` is shown of the `pending` dependencies before starting anyway: the works it sees and whether
  there is something it does not. No number and nothing else of the hidden ones (WK38).
  """
  def shown(%Deps{} = d, actor, pending) do
    {seen, unseen} = Enum.split_with(pending, fn {_dep, on} -> seen?(d, actor, on) end)
    %{works: Enum.map(seen, fn {_dep, on} -> short(on) end), hidden: unseen != []}
  end

  @doc "Whether two of `shown/3` say the same, in whatever order."
  def same?(%{works: a, hidden: hidden}, %{works: b, hidden: hidden}),
    do: Enum.sort_by(a, & &1.id) == Enum.sort_by(b, & &1.id)

  def same?(_seen, _shown), do: false

  @doc "Whether the reader sees the work."
  def seen?(%Deps{} = d, actor, %{area: area}), do: Context.can_see_area?(d, actor, area)
  def seen?(_d, _actor, _work), do: false

  @doc "`waiting` and, for a standing work, `waiting_on_hidden`."
  def fields(%Deps{} = d, actor, %Work{} = work, {rows, targets}) do
    own = Map.get(rows, work.id, [])

    hidden? =
      Work.open?(work) and
        Enum.any?(
          Dependencies.pending(own, targets),
          &(not seen?(d, actor, targets[&1.depends_on]))
        )

    base = %{waiting: Dependencies.waiting?(work, own, targets)}
    if hidden?, do: Map.put(base, :waiting_on_hidden, true), else: base
  end

  @doc "What `get` adds: `depends_on`, `dependents`, and the history of the dependencies the reader sees."
  def detail(%Deps{} = d, actor, %Work{} = work) do
    {rows, targets} = loaded = load(d, [work.id])
    own = Map.get(rows, work.id, [])
    seen = Enum.filter(own, &seen?(d, actor, targets[&1.depends_on]))

    depends_on =
      for dep <- Dependencies.live(seen), do: short(targets[dep.depends_on])

    fields =
      d
      |> fields(actor, work, loaded)
      |> Map.put(:depends_on, depends_on)
      |> Map.merge(dependents(d, actor, work))

    {fields, history(work.history, seen, own -- seen)}
  end

  defp dependents(d, actor, work) do
    rows = d.dependencies.dependents(d.scope, work.id)
    found = works(d, Enum.map(rows, & &1.work_id))

    seen =
      for %{work_id: id} <- rows, seen?(d, actor, found[id]), do: short(found[id])

    {shown, more} = Enum.split(seen, @max_dependents)
    if more == [], do: %{dependents: shown}, else: %{dependents: shown, dependents_more: true}
  end

  defp short(work), do: %{id: work.id, title: work.title, state: work.state}

  # who added and took off what, among the entries of the work by their date. The reason is free text that may
  # name what the reader does not see: it is read only when it sees every work of that change (WK38).
  defp history(entries, [], _unseen), do: entries

  defp history(entries, rows, unseen) do
    secret = MapSet.new(Enum.flat_map(unseen, &changes/1))
    why = &if(MapSet.member?(secret, {&1, &2}), do: nil, else: &3)

    said =
      Enum.flat_map(rows, fn dep ->
        added =
          entry(
            dep.added_at,
            dep.added_by,
            :dependency_added,
            dep.depends_on,
            why.(dep.added_by, dep.added_at, dep.added_reason)
          )

        if dep.removed_at,
          do: [
            added,
            entry(
              dep.removed_at,
              dep.removed_by,
              :dependency_removed,
              dep.depends_on,
              why.(dep.removed_by, dep.removed_at, dep.removed_reason)
            )
          ],
          else: [added]
      end)

    Enum.sort_by(entries ++ said, & &1.at, DateTime)
  end

  # who made each call that changed this dependency, and when
  defp changes(dep),
    do: [{dep.added_by, dep.added_at}, {dep.removed_by, dep.removed_at}]

  defp entry(at, by, kind, id, reason),
    do: %{at: at, by: by, kind: kind, detail: %{id: id}, reason: reason}
end
