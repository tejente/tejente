defmodule Tejente.Knowledge.Workflows.Domain.Phases do
  @moduledoc """
  WF3: the matrix of phases of a template, checked as a whole. The first phase is where a case
  starts. `next` and the branches make a graph without cycles; only a blocked exit may go back, to a
  phase that leads to it. Every phase is reached from the first one. A refusal names the phase.
  """
  alias Tejente.Knowledge.Shared.Domain.{DomainError, IsoDuration}
  alias Tejente.Knowledge.Workflows.Domain.Phase

  @max_phases 30
  @max_name 100
  @max_closes 2000
  @max_title 200
  @max_description 4000
  @responsibles [:person, :agent_of, :role, :system]

  @typedoc "Says whether a responsible exists, or why not."
  @type check :: (Phase.responsible() -> :ok | {:error, String.t()})

  @doc "The phases of `raw` (maps with atom keys), or `invalid_workflow` naming the first phase at fault."
  @spec validate(term(), check()) :: {:ok, [Phase.t()]} | {:error, DomainError.t()}
  def validate(raw, check) do
    size!(raw)
    phases = raw |> Enum.with_index(1) |> Enum.map(&phase!(&1, check))
    unique!(phases)
    targets!(phases)
    acyclic!(phases)
    reachable!(phases)
    {:ok, phases}
  rescue
    e in DomainError -> {:error, e}
  end

  defp refuse!(message), do: raise(DomainError.new(:invalid_workflow, message))
  defp refuse!(name, message), do: refuse!(~s(Phase "#{name}": #{message}))

  defp size!(raw) do
    cond do
      not is_list(raw) or raw == [] -> refuse!("A workflow needs at least one phase")
      length(raw) > @max_phases -> refuse!("A workflow has at most #{@max_phases} phases")
      true -> :ok
    end
  end

  # ── one phase ──────────────────────────────────────────────────────────────

  defp phase!({%{} = raw, index}, check) do
    name = trimmed(raw[:name])
    if is_nil(name), do: refuse!("Phase #{index} has no name")
    if String.length(name) > @max_name, do: refuse!(name, "name has at most #{@max_name}")

    phase = %Phase{
      name: name,
      responsible: responsible!(name, raw[:responsible], check),
      closes: text!(name, "closes", raw[:closes], @max_closes, true),
      work_title: text!(name, "workTitle", raw[:work_title], @max_title, true),
      work_description:
        text!(name, "workDescription", raw[:work_description], @max_description, false),
      next: trimmed(raw[:next]),
      branches: branches!(name, raw[:branches], trimmed(raw[:next])),
      expected_time: duration!(name, trimmed(raw[:expected_time])),
      blocked_exit: trimmed(raw[:blocked_exit]),
      requires_approval: raw[:requires_approval] == true
    }

    %{
      phase
      | on_overdue: on_overdue!(phase, trimmed(raw[:on_overdue])),
        blocked_handoff: handoff!(phase, raw[:blocked_handoff], check)
    }
  end

  defp phase!({_other, index}, _check), do: refuse!("Phase #{index} is not an object")

  defp on_overdue!(_phase, nil), do: nil

  defp on_overdue!(%{name: name, expected_time: nil}, _value),
    do: refuse!(name, "onOverdue goes with expectedTime")

  defp on_overdue!(_phase, "notify"), do: nil
  defp on_overdue!(%{responsible: %{role: _}}, "reopen"), do: "reopen"

  defp on_overdue!(%{name: name}, "reopen"),
    do: refuse!(name, "onOverdue reopen is only for a phase of a role")

  defp on_overdue!(%{name: name}, _value), do: refuse!(name, "onOverdue is notify or reopen")

  defp handoff!(_phase, nil, _check), do: nil

  defp handoff!(%{name: name, blocked_exit: exit}, _handoff, _check) when not is_nil(exit),
    do: refuse!(name, "give blockedExit or blockedHandoff, not both")

  defp handoff!(%{name: name}, %{} = handoff, check) do
    case for key <- [:person, :agent_of, :role], id = trimmed(handoff[key]), do: {key, id} do
      [{key, id}] when key != :agent_of ->
        found = %{key => id}

        case check.(found) do
          :ok -> found
          {:error, why} -> refuse!(name, "blockedHandoff: #{why}")
        end

      _ ->
        refuse!(name, "blockedHandoff is exactly one of person or role")
    end
  end

  defp handoff!(%{name: name}, _other, _check),
    do: refuse!(name, "blockedHandoff is exactly one of person or role")

  defp trimmed(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      text -> text
    end
  end

  defp trimmed(_value), do: nil

  defp text!(name, field, value, max, required?) do
    text = trimmed(value)

    cond do
      required? and is_nil(text) -> refuse!(name, "#{field} is required")
      text && String.length(text) > max -> refuse!(name, "#{field} has at most #{max} characters")
      true -> text
    end
  end

  defp responsible!(name, %{} = responsible, check) do
    given = for key <- @responsibles, id = trimmed(responsible[key]), do: {key, id}

    case given do
      [{key, id}] ->
        found = %{key => id}

        case check.(found) do
          :ok -> found
          {:error, why} -> refuse!(name, "responsible: #{why}")
        end

      _ ->
        one_responsible!(name)
    end
  end

  defp responsible!(name, _other, _check), do: one_responsible!(name)

  defp one_responsible!(name),
    do: refuse!(name, "responsible is exactly one of person, agentOf, role or system")

  defp branches!(_name, nil, _next), do: nil
  defp branches!(_name, [], _next), do: nil

  defp branches!(name, _branches, next) when not is_nil(next),
    do: refuse!(name, "give next or branches, not both")

  defp branches!(name, [_, _, _ | _], _next),
    do: refuse!(name, "more than two branches: a phase asks one yes/no question")

  defp branches!(name, branches, _next) do
    found =
      Enum.map(branches, fn branch ->
        case trimmed(branch[:to]) do
          nil -> %{answer: branch[:answer]}
          to -> %{answer: branch[:answer], to: to}
        end
      end)

    if Enum.sort(Enum.map(found, & &1.answer)) != ["no", "yes"],
      do: refuse!(name, ~s(branches are one with answer "yes" and one with answer "no"))

    Enum.sort_by(found, & &1.answer, :desc)
  end

  defp duration!(_name, nil), do: nil

  defp duration!(name, value) do
    case IsoDuration.new(value) do
      {:ok, _} -> value
      {:error, _} -> refuse!(name, "expectedTime is an ISO 8601 duration such as P2D or P1W")
    end
  end

  # ── the matrix ─────────────────────────────────────────────────────────────

  defp unique!(phases) do
    Enum.reduce(phases, MapSet.new(), fn phase, seen ->
      if MapSet.member?(seen, phase.name),
        do: refuse!(phase.name, "the name is used twice")

      MapSet.put(seen, phase.name)
    end)
  end

  defp targets!(phases) do
    names = MapSet.new(phases, & &1.name)

    for phase <- phases,
        target <- Phase.follows(phase) ++ List.wrap(phase.blocked_exit),
        not MapSet.member?(names, target),
        do: refuse!(phase.name, ~s(unknown phase "#{target}"))
  end

  # `next` and branches first; then the blocked exits that do not go back, which may close no loop.
  defp acyclic!(phases) do
    flow = Map.new(phases, &{&1.name, Phase.follows(&1)})
    no_cycle!(phases, flow)

    all =
      Map.new(phases, fn %{name: name, blocked_exit: exit} ->
        sideways = if exit && not back?(flow, exit, name), do: [exit], else: []
        {name, flow[name] ++ sideways}
      end)

    no_cycle!(phases, all)
  end

  # `exit` is an earlier phase of `name`: it leads to it by `next` and branches.
  defp back?(flow, exit, name), do: exit != name and MapSet.member?(reached(flow, [exit]), name)

  defp no_cycle!(phases, graph),
    do: Enum.reduce(phases, MapSet.new(), &visit!(&1.name, graph, [], &2))

  # depth first: `path` is where we come from, `done` what is known to lead to no loop
  defp visit!(name, graph, path, done) do
    cond do
      MapSet.member?(done, name) ->
        done

      name in path ->
        loop = [name | Enum.take_while(path, &(&1 != name))] |> Enum.reverse()

        refuse!(
          hd(path),
          "cycle #{Enum.join([name | loop], " -> ")}: only a blocked exit may go back, " <>
            "to an earlier phase"
        )

      true ->
        graph[name]
        |> Enum.reduce(done, &visit!(&1, graph, [name | path], &2))
        |> MapSet.put(name)
    end
  end

  defp reachable!([first | _] = phases) do
    graph =
      Map.new(phases, &{&1.name, Phase.follows(&1) ++ List.wrap(&1.blocked_exit)})

    seen = reached(graph, [first.name])

    for phase <- phases,
        not MapSet.member?(seen, phase.name),
        do: refuse!(phase.name, ~s(cannot be reached from the first phase "#{first.name}"))
  end

  defp reached(graph, from), do: walk(graph, from, MapSet.new())

  defp walk(_graph, [], seen), do: seen

  defp walk(graph, [name | rest], seen) do
    if MapSet.member?(seen, name),
      do: walk(graph, rest, seen),
      else: walk(graph, graph[name] ++ rest, MapSet.put(seen, name))
  end
end
