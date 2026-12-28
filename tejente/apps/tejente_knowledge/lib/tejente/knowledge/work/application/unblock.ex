defmodule Tejente.Knowledge.Work.Application.Unblock do
  @moduledoc """
  Tells that a work is free, or that what it waits for will not be done (SPRINT-144, WK35–WK37). It is decided
  after what changed it is saved, never inside: with two works closed at once, whoever commits last sees both.
  The network sends the handoffs, each under the lock of the area of the waiting work, where it is checked
  again and its request id is looked for, and then what was told is recorded. So it can run any number of
  times, on any server, and tells once.
  """
  require Logger

  alias Tejente.Knowledge.Handoffs.Application.{Send, Support}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Application.{Declare, Waiting}
  alias Tejente.Knowledge.Work.Domain.{Dependencies, Work}

  # of the works a closing frees, how many are told at once: the periodic process does the rest
  @inline 100
  @max_text 2000
  # what will never get through: trying again tells nobody
  @final [:unknown_recipient, :anchor_not_found, :conflict]

  @doc "After these works were closed: tells the works that waited for them. Never fails who closed them."
  def closed(%Deps{} = d, ids) do
    works(d, d.dependencies.waiters(d.scope, ids, @inline))
  rescue
    error -> logged(d, "after closing #{Enum.join(ids, ", ")}", error)
  end

  @doc "Tells what there is to tell about these works. Never fails who called."
  def works(%Deps{} = d, ids) do
    Enum.each(ids, &safely(d, &1))
  end

  @doc "Settles one work: true when something was told. A failure is logged and tried again later."
  def safely(%Deps{} = d, id) do
    settle(%{d | scope: %{d.scope | caller: nil}}, id)
  rescue
    error -> logged(d, "for #{id}", error)
  end

  # the periodic process tells what is left
  defp logged(d, what, error) do
    Logger.warning(
      "what works wait for not told #{what} of #{d.scope.network_id}: " <>
        Exception.message(error)
    )

    false
  end

  defp settle(d, id) do
    case d.dependencies.of_works(d.scope, [id]) do
      [] -> false
      rows -> settle(d, d.work.get(d.scope, id), rows)
    end
  end

  defp settle(d, work, rows) do
    targets = Waiting.targets(d, rows)
    owing = Enum.filter(rows, & &1.owes_free)

    cond do
      owing != [] and Dependencies.pending(rows, targets) == [] -> release(d, work, owing)
      match?(%Work{state: :open}, work) -> stuck(d, work, rows, targets)
      true -> false
    end
  end

  defp release(d, %Work{state: :open} = work, owing), do: free(d, work, owing)
  defp release(d, work, owing), do: clear(d, work, owing)

  # ── free ────────────────────────────────────────────────────────────────────

  # a work already started or closed gets no notice
  defp clear(_d, nil, _owing), do: false

  defp clear(d, work, owing) do
    d.uow.in_area(d.scope, work.area, fn tx ->
      work = d.work.get(tx, work.id)
      rows = d.dependencies.of_works(tx, [work.id])

      if work.state != :open and Dependencies.pending(rows, Waiting.targets(d, rows)) == [],
        do: forget(d, tx, still_owing(rows, owing))

      false
    end)
  end

  defp free(d, work, owing) do
    episode = episode(owing)

    told =
      for to <- free_recipients(d, work, Enum.map(owing, & &1.freed_by)) do
        request = "work_free:#{work.id}:#{episode}:#{to}"
        still = &(free_under(d, &1, work.id, owing) != nil)

        notify(d, work, to, request, free_text(work), still)
      end

    Enum.all?(told, &(&1 == :ok or &1 in @final)) and mark_free(d, work, owing)
  end

  # the work and the dependencies that still owe, while it is still free and not started
  defp free_under(d, tx, id, owing) do
    work = d.work.get(tx, id)
    rows = d.dependencies.of_works(tx, [id])
    due = still_owing(rows, owing)

    if work.state == :open and due != [] and
         Dependencies.pending(rows, Waiting.targets(d, rows)) == [],
       do: {work, due}
  end

  defp mark_free(d, work, owing) do
    d.uow.in_area(d.scope, work.area, fn tx ->
      case free_under(d, tx, work.id, owing) do
        nil ->
          false

        {current, due} ->
          forget(d, tx, due)
          ctx = Context.new(d, Support.system_actor())

          Context.emit(ctx, tx, "WorkUnblocked", "work:#{current.id}", current.area, %{})
          true
      end
    end)
  end

  defp still_owing(rows, owing) do
    ids = MapSet.new(owing, & &1.id)
    Enum.filter(rows, &(&1.owes_free and MapSet.member?(ids, &1.id)))
  end

  defp forget(d, tx, rows),
    do: Enum.each(rows, &(:ok = d.dependencies.save(tx, %{&1 | owes_free: false})))

  # the assignees; for a role work with nobody, the role; else the author. Not who took the last one off.
  defp free_recipients(d, %Work{assignees: [], role: role} = work, freed_by)
       when is_binary(role) do
    if holders(d, role, work) -- freed_by == [], do: [], else: [role]
  end

  defp free_recipients(_d, %Work{assignees: [], author: author}, freed_by),
    do: [author] -- freed_by

  defp free_recipients(_d, %Work{assignees: assignees}, freed_by),
    do: Enum.map(assignees, & &1.id) -- freed_by

  defp free_text(work),
    do:
      "#{Work.free_opening()}#{work.title}\n\nYa no espera a ningún otro trabajo. Confirmar este " <>
        "handoff lo empieza."

  # ── stuck ───────────────────────────────────────────────────────────────────

  defp stuck(d, work, rows, targets) do
    ended = Dependencies.stuck(rows, targets)

    case Enum.filter(ended, &is_nil(&1.stuck_told_at)) do
      [] ->
        false

      new ->
        episode = episode(new)
        before = ended -- new

        told =
          for to <- stuck_recipients(d, work) do
            tell_stuck(d, work, to, %{new: new, before: before, targets: targets, key: episode})
          end

        Enum.all?(told, &(&1 == :ok or &1 in @final)) and mark_stuck(d, work, new)
    end
  end

  defp stuck_recipients(d, work) do
    owner = Context.must_area(d, work.area).owner

    owners =
      case owner do
        "role:" <> _ ->
          for actor <- d.access.actors(d.scope),
              actor.kind == :person,
              owner in actor.roles,
              Context.can_see_area?(d, actor, work.area),
              do: actor.id

        person ->
          [person]
      end

    Enum.uniq(Enum.map(work.assignees, & &1.id) ++ [work.author] ++ owners)
  end

  defp tell_stuck(d, work, to, %{new: new, targets: targets, before: before, key: key}) do
    case Context.resolve(d, to) do
      nil ->
        :unknown_recipient

      actor ->
        sees? = &Waiting.seen?(d, actor, targets[&1.depends_on])
        {seen, unseen} = Enum.split_with(new, sees?)

        # told of something hidden before: saying it again would count what is hidden
        if seen == [] and Enum.any?(before, &(not sees?.(&1))) do
          :ok
        else
          request = "work_stuck:#{work.id}:#{key}:#{to}"
          text = stuck_text(work, Enum.map(seen, &targets[&1.depends_on]), unseen != [])
          notify(d, work, to, request, text, &(stuck_under(d, &1, work.id, new) != []))
        end
    end
  end

  # the rows still to tell, while the work still waits
  defp stuck_under(d, tx, id, new) do
    ids = MapSet.new(new, & &1.id)

    if d.work.get(tx, id).state == :open do
      for dep <- Dependencies.live(d.dependencies.of_works(tx, [id])),
          MapSet.member?(ids, dep.id) and is_nil(dep.stuck_told_at),
          do: dep
    else
      []
    end
  end

  defp mark_stuck(d, work, new) do
    d.uow.in_area(d.scope, work.area, fn tx ->
      now = Context.now(d)
      rows = stuck_under(d, tx, work.id, new)

      for dep <- rows, do: :ok = d.dependencies.save(tx, %{dep | stuck_told_at: now})
      rows != []
    end)
  end

  defp stuck_text(work, seen, hidden?) do
    named = Enum.map(seen, &"#{Declare.named(&1)}, #{ended(&1.state)}")

    named =
      if hidden?, do: named ++ ["algo que no puedes ver y que no se va a hacer"], else: named

    "No se puede empezar: #{work.title} (#{work.id})\n\nEspera a: #{Enum.join(named, "; ")}.\n\n" <>
      "No quedará libre hasta que se quite de sus dependencias o se cambie (work update, " <>
      "removeDependsOn)."
  end

  defp ended(:rejected), do: "rechazado"
  defp ended(:obsolete), do: "obsoleto"

  # ── sending ─────────────────────────────────────────────────────────────────

  # `:ok`, or the code of why it did not go out
  defp notify(d, work, to, request, text, still) do
    sent = &(d.idempotency.get(&1, Context.idempotency_key("handoff_send", request)) == nil)

    cmd = %{
      request_id: request,
      to: to,
      agent: Work.agent_of(work, to),
      work_id: work.id,
      text: String.slice(text, 0, @max_text)
    }

    opts = %{still: &(sent.(&1) and still.(&1))}

    opts =
      if String.starts_with?(to, "role:"),
        do: Map.put(opts, :members, holders(d, to, work)),
        else: opts

    case Send.run_as_system(d, cmd, opts) do
      {:ok, _} -> :ok
      {:error, %{code: code}} -> code
    end
  end

  defp holders(d, role, work) do
    for actor <- d.access.actors(d.scope),
        role in actor.roles,
        Context.can_see_area?(d, actor, work.area),
        do: actor.id
  end

  # the same for whoever looks at the same dependencies
  defp episode(rows) do
    :sha256
    |> :crypto.hash(rows |> Enum.map(& &1.id) |> Enum.sort() |> Enum.join(","))
    |> Base.url_encode64(padding: false)
  end
end
