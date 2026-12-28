defmodule Tejente.Knowledge.CasePhaseFiguresTest do
  @moduledoc "WF81–WF83 (ADR-082): the figures of a set of cases, worked out by hand."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Cases.Domain.{Case, PhaseFigures}
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Domain.{Phase, WorkflowVersion}

  @t0 ~U[2026-03-02 09:00:00Z]
  @now ~U[2026-04-01 09:00:00Z]
  @period %{since: ~U[2026-03-01 00:00:00Z], until: @now}

  defp at(seconds), do: DateTime.add(@t0, seconds, :second)

  defp version(number, phases) do
    %WorkflowVersion{
      id: "wfv_#{number}",
      workflow_id: "workflow_1",
      area: "projects",
      number: number,
      name: "Proposals",
      phases: Enum.map(phases, &struct(Phase, name: &1)),
      author: "pedro",
      created_at: @t0,
      state: :approved
    }
  end

  defp move(from, to, seconds),
    do: %{at: at(seconds), by: "x", kind: :state, detail: %{from: from, to: to}, reason: nil}

  # a visit of `phase` opened at 0: `waiting`, then `busy` in progress, then `held` blocked, then unblocked
  # and closed `outcome`; `busy: nil` closes it without being taken
  defp visit(id, phase, waiting, busy, held \\ 0, opts \\ []) do
    outcome = Keyword.get(opts, :outcome, :done)
    closed = waiting + (busy || 0) + held
    state = if outcome == :blocked, do: :obsolete, else: outcome

    history =
      cond do
        is_nil(busy) ->
          [move(:open, state, closed)]

        held == 0 ->
          [move(:open, :in_progress, waiting), move(:in_progress, state, closed)]

        true ->
          [
            move(:open, :in_progress, waiting),
            move(:in_progress, :blocked, waiting + busy),
            move(:blocked, :in_progress, closed),
            move(:in_progress, state, closed)
          ]
      end

    step = %{
      phase: phase,
      visit: Keyword.get(opts, :visit, 1),
      work_id: id,
      opened_at: at(0),
      closed_at: at(closed),
      outcome: outcome
    }

    {step,
     %Work{
       id: id,
       area: "projects",
       title: phase,
       author: "x",
       created_at: @t0,
       state: state,
       history: history,
       late_at: opts[:late_at]
     }}
  end

  defp running(id, phase, opened) do
    step = %{
      phase: phase,
      visit: 1,
      work_id: id,
      opened_at: at(opened),
      closed_at: nil,
      outcome: nil
    }

    {step,
     %Work{
       id: id,
       area: "projects",
       title: phase,
       author: "x",
       created_at: at(opened),
       history: []
     }}
  end

  defp a_case(n, visits, fields \\ []) do
    steps = Enum.map(visits, &elem(&1, 0))

    c =
      struct!(
        %Case{
          id: "case_#{n}",
          area: "projects",
          workflow_id: "workflow_1",
          version_id: "wfv_1",
          version: 1,
          name: "Acme #{n}",
          author: "marta",
          created_at: at(0),
          steps: steps,
          phase: steps != [] && List.last(steps).phase
        },
        fields
      )

    {c, visits}
  end

  defp figures(entries, versions \\ [version(1, ["Plan", "Build"])], period \\ @period) do
    cases = Enum.map(entries, &elem(&1, 0))
    works = Map.new(Enum.flat_map(entries, &elem(&1, 1)), fn {_, w} -> {w.id, w} end)
    PhaseFigures.figures(cases, works, versions, Map.put(period, :now, @now))
  end

  defp phase(result, name), do: Enum.find(result.phases, &(&1.phase == name))

  # ten visits of Plan: waiting 10·n, in progress 80·n, blocked 10·n, total 100·n
  defp ten(count) do
    for n <- 1..count,
        do: a_case(n, [visit("w#{n}", "Plan", 10 * n, 80 * n, 10 * n)])
  end

  test "WF81 counts, median, 90th percentile and the times of each state are those worked out by hand" do
    result = figures(Enum.shuffle(ten(10)))
    plan = phase(result, "Plan")

    assert plan.visits == 10
    assert plan.again == 0
    assert plan.blocked == 10
    assert plan.late == 0
    assert plan.taken == 10
    assert plan.untaken == 0
    # nearest rank: of 100, 200 … 1000 the median is the 5th and the 90th percentile the 9th
    assert plan.median_seconds == 500
    assert plan.p90_seconds == 900
    assert plan.waiting_median_seconds == 50
    assert plan.in_progress_median_seconds == 400
    assert plan.blocked_median_seconds == 50
    refute Map.has_key?(plan, :notices)
  end

  test "WF81 with 4 visits there is no median, with 5 there is, and the notice says why" do
    four = phase(figures(ten(4)), "Plan")
    refute Map.has_key?(four, :median_seconds)
    refute Map.has_key?(four, :waiting_median_seconds)
    assert four.visits == 4
    assert Enum.any?(four.notices, &(&1 =~ "median needs 5 visits"))

    five = phase(figures(ten(5)), "Plan")
    assert five.median_seconds == 300
    assert five.waiting_median_seconds == 30
    refute Map.has_key?(five, :p90_seconds)
    assert Enum.any?(five.notices, &(&1 =~ "90th percentile needs 10"))
  end

  test "WF81 with 9 visits there is no 90th percentile, with 10 there is" do
    nine = phase(figures(ten(9)), "Plan")
    assert nine.median_seconds == 500
    refute Map.has_key?(nine, :p90_seconds)
    assert phase(figures(ten(10)), "Plan").p90_seconds == 900
  end

  test "WF81 a work closed without being taken counts in the total and not in the split, and is said" do
    taken = for n <- 1..5, do: a_case(n, [visit("w#{n}", "Plan", 10, 10 * n)])
    untaken = a_case(6, [visit("w6", "Plan", 10_000, nil)])
    purged = a_case(7, [visit("w7", "Plan", 5_000, 1)])
    {c, _} = purged
    plan = phase(figures(taken ++ [untaken, {c, []}]), "Plan")

    assert plan.visits == 7
    assert plan.taken == 5
    assert plan.untaken == 1
    assert plan.unknown == 1
    # totals: 20, 30, 40, 50, 60, 5001, 10000 -> the 4th
    assert plan.median_seconds == 50
    assert plan.waiting_median_seconds == 10
    assert plan.in_progress_median_seconds == 30
    assert Enum.any?(plan.notices, &(&1 =~ "1 visit not split"))
  end

  test "WF81 late visits and second visits count one each" do
    one = a_case(1, [visit("w1", "Plan", 1, 1, 0, late_at: at(1))])
    twice = a_case(2, [visit("w2", "Plan", 1, 1, 9, late_at: at(2), visit: 2)])
    plan = phase(figures([one, twice]), "Plan")

    assert plan.late == 2
    assert plan.again == 1
    assert plan.blocked == 1
  end

  test "WF81 what did not finish stays apart, and the phase of a cancelled case is neither open nor finished" do
    rejected = a_case(1, [visit("w1", "Plan", 5, 5, 0, outcome: :rejected)])
    obsolete = a_case(2, [visit("w2", "Plan", 5, 5, 0, outcome: :obsolete)])
    cancelled = a_case(3, [running("w3", "Plan", 0)], state: :cancelled, ended_at: at(50))
    first = a_case(4, [running("w4", "Plan", 0)])
    second = a_case(5, [running("w5", "Plan", 100)])
    third = a_case(6, [running("w6", "Plan", 300)])
    result = figures([rejected, obsolete, cancelled, first, second, third])
    plan = phase(result, "Plan")

    assert {plan.visits, plan.rejected, plan.obsolete, plan.cancelled} == {0, 1, 1, 1}
    age = DateTime.diff(@now, @t0)
    assert plan.open == %{count: 3, median_seconds: age - 100, oldest_seconds: age}
  end

  test "WF82 the cases ended, cancelled, open and stuck, with the times of the ended ones" do
    done =
      for n <- 1..10,
          do: a_case(n, [], state: :done, ended_at: at(1_000 * n))

    cancelled = a_case(11, [], state: :cancelled, ended_at: at(7))
    open = a_case(12, [running("w12", "Plan", 0)])
    closed = a_case(13, [visit("w13", "Plan", 1, 1, 0, outcome: :rejected)])
    stalled = a_case(14, [], stalled: %{phase: "Build", reason: "nobody", at: at(1)})
    cases = figures(done ++ [cancelled, open, closed, stalled]).cases

    assert cases == %{
             done: 10,
             cancelled: 1,
             open: 3,
             stuck: 2,
             median_seconds: 5_000,
             p90_seconds: 9_000
           }
  end

  test "WF82 a visit and a case belong to the period by when they ended, both bounds in, open ones always" do
    period = %{since: at(100), until: at(200)}

    cases = [
      a_case(1, [visit("w1", "Plan", 0, 99)], state: :done, ended_at: at(99)),
      a_case(2, [visit("w2", "Plan", 0, 100)], state: :done, ended_at: at(100)),
      a_case(3, [visit("w3", "Plan", 0, 200)], state: :done, ended_at: at(200)),
      a_case(4, [visit("w4", "Plan", 0, 201)], state: :done, ended_at: at(201)),
      # its case ended in the period, its visit before it
      a_case(5, [visit("w5", "Plan", 0, 50)], state: :done, ended_at: at(150)),
      a_case(6, [running("w6", "Build", 5_000)])
    ]

    result = figures(cases, [version(1, ["Plan", "Build"])], period)

    assert phase(result, "Plan").visits == 2
    assert result.cases.done == 3
    assert phase(result, "Build").open.count == 1
    assert result.cases.open == 1
  end

  test "WF83 phases go by name in the order of the approved version, the gone ones after, versions said" do
    versions = [version(1, ["Plan", "Review"]), version(2, ["Build", "Plan"])]

    cases = [
      a_case(1, [visit("w1", "Plan", 1, 1), visit("w2", "Review", 1, 1)]),
      a_case(2, [visit("w3", "Plan", 1, 1)], version: 2)
    ]

    result = figures(cases, versions)

    assert Enum.map(result.phases, &{&1.phase, &1[:gone], &1.visits}) ==
             [{"Build", nil, 0}, {"Plan", nil, 2}, {"Review", true, 1}]

    assert result.versions == [1, 2]
    assert Enum.any?(result.notices, &(&1 =~ "versions 1, 2"))
    assert Enum.any?(result.notices, &(&1 =~ "calendar time"))
  end

  test "WF83 no case answers zeros for every phase of the approved version" do
    result = figures([])

    assert result.cases == %{done: 0, cancelled: 0, open: 0, stuck: 0}
    assert result.versions == []

    assert [%{phase: "Plan", visits: 0, open: %{count: 0}} = plan, %{phase: "Build"}] =
             result.phases

    refute Map.has_key?(plan, :median_seconds)
    refute Map.has_key?(plan, :notices)
  end

  test "WF81 steps that cannot be read are counted apart and never give a time" do
    {step, work} = visit("w1", "Plan", 10, 10)
    backwards = {%{step | closed_at: at(-5)}, work}
    untold = {%{step | work_id: "w2", closed_at: nil}, %{work | id: "w2"}}
    result = figures([a_case(1, [backwards]), a_case(2, [untold], state: :done, ended_at: nil)])
    plan = phase(result, "Plan")

    assert plan.visits == 0
    assert plan.unreadable == 2
    assert result.cases.unreadable == 1
  end
end
