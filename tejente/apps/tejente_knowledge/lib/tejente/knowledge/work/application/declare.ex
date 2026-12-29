defmodule Tejente.Knowledge.Work.Application.Declare do
  @moduledoc """
  Adding and taking off what a work waits for (SPRINT-144, WK30–WK32), inside the unit of work of who changes
  the work: it holds the lock of its area and, when it adds, `lock/0`, so that two changes at once never close
  a circle. Only what the caller sees is added or taken off.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Application.{Support, Waiting}
  alias Tejente.Knowledge.Work.Domain.{Dependencies, Dependency}

  @lock "_work_dependencies"

  @doc "The lock of the network for dependencies, taken together with that of the area."
  def lock, do: @lock

  @doc "The ids a command gives, as they came: at most 20, never anything but text."
  def ids!(value) do
    ids = List.wrap(value)

    if not Enum.all?(ids, &(is_binary(&1) and &1 != "")),
      do: Context.fail!(:invalid_input, "A dependency is the id of a work")

    ids = Enum.uniq(ids)
    if length(ids) > Dependencies.max(), do: too_many!(), else: ids
  end

  @doc """
  Makes `work` wait for `add` and stop waiting for `remove`. Returns the ids that changed, empty when nothing
  did. The same answer for a hidden and a missing work to wait for; taking off what the caller does not see, or
  what is not there, does nothing.
  """
  def run(%Deps{} = d, actor, tx, work, add, remove, %{at: now, reason: reason}) do
    wanted = wanted!(d, actor, work, add)
    rows = d.dependencies.of_works(tx, [work.id])
    targets = Map.merge(Waiting.targets(d, rows), wanted)
    live = Dependencies.live(rows)

    gone =
      Enum.filter(
        live,
        &(&1.depends_on in remove and &1.depends_on not in add and
            Waiting.seen?(d, actor, targets[&1.depends_on]))
      )

    kept = live -- gone
    new = add -- Enum.map(kept, & &1.depends_on)

    :ok = waitable!(Enum.map(new, &wanted[&1]))
    :ok = within_limit!(d, actor, kept, targets, new)
    :ok = no_circle!(d, actor, tx, work, new)

    added = Enum.map(new, &added(d, actor, work, wanted[&1], {now, reason}))

    # who leaves it with nothing to wait for is not told that it is free
    freed? =
      Dependencies.pending(live, targets) != [] and
        Dependencies.pending(kept ++ added, targets) == []

    removed =
      for dep <- gone,
          do: %{
            dep
            | removed_by: actor.id,
              removed_at: now,
              freed_by: (freed? && actor.id) || nil,
              removed_reason: reason
          }

    for dep <- removed ++ added, do: :ok = d.dependencies.save(tx, dep)
    Enum.map(removed ++ added, & &1.depends_on)
  end

  # asked for every one, so that one already there answers as it would when new
  defp wanted!(d, actor, work, add) do
    if work.id in add,
      do: Context.fail!(:invalid_input, "A work cannot depend on itself")

    Map.new(add, &{&1, Support.visible!(d, actor, &1, d.scope)})
  end

  defp added(d, actor, work, on, {now, reason}) do
    %Dependency{
      id: Context.next_id(d, "dependency"),
      work_id: work.id,
      depends_on: on.id,
      added_by: actor.id,
      added_at: now,
      added_reason: reason,
      owes_free: on.state != :done
    }
  end

  defp waitable!(works) do
    case Enum.find(works, &(&1.state in [:rejected, :obsolete])) do
      nil ->
        :ok

      work ->
        Context.fail!(
          :invalid_input,
          "Work #{work.id} is #{work.state}: a work cannot wait for it"
        )
    end
  end

  # what the caller does not see is not counted: the refusal would tell how much there is
  defp within_limit!(_d, _actor, _kept, _targets, []), do: :ok

  defp within_limit!(d, actor, kept, targets, new) do
    seen = Enum.count(kept, &Waiting.seen?(d, actor, targets[&1.depends_on]))
    if seen + length(new) > Dependencies.max(), do: too_many!(), else: :ok
  end

  defp too_many!,
    do: Context.fail!(:invalid_input, "At most #{Dependencies.max()} dependencies per work")

  defp no_circle!(_d, _actor, _tx, _work, []), do: :ok

  defp no_circle!(d, actor, tx, work, new) do
    edges = d.dependencies.reachable(tx, new)
    known = Waiting.works(d, new ++ Enum.flat_map(edges, &Tuple.to_list/1))
    known = Map.put(known, work.id, work)
    seen? = &Waiting.seen?(d, actor, known[&1])

    refuse_circle!(Dependencies.circle(work.id, new, edges, seen?), seen?, known)
  end

  defp refuse_circle!(nil, _seen?, _known), do: :ok

  defp refuse_circle!(path, seen?, known) do
    label = fn id -> if seen?.(id), do: named(known[id]) end

    Context.fail!(
      :dependency_circle,
      "That would close a circle: #{Dependencies.path_text(path, label)}"
    )
  end

  @doc "A work in an error message."
  def named(work), do: ~s|"#{work.title}" (#{work.id})|
end
