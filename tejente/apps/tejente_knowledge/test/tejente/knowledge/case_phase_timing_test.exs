defmodule Tejente.Knowledge.CasePhaseTimingTest do
  @moduledoc "WF80 (ADR-082): the times of one visit of a phase, from its step, its work and its case."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Cases.Domain.{Case, PhaseTiming}
  alias Tejente.Knowledge.Work.Domain.Work

  @t0 ~U[2026-03-02 09:00:00Z]
  defp at(seconds), do: DateTime.add(@t0, seconds, :second)

  defp step(fields) do
    Map.merge(
      %{
        phase: "Draft",
        visit: 1,
        work_id: "w1",
        opened_at: at(0),
        closed_at: nil,
        outcome: nil
      },
      Map.new(fields)
    )
  end

  defp a_case(steps, fields \\ []) do
    struct!(
      %Case{
        id: "case_1",
        area: "projects",
        workflow_id: "workflow_1",
        version_id: "wfv_1",
        version: 1,
        name: "Acme",
        author: "marta",
        created_at: at(0),
        steps: steps
      },
      fields
    )
  end

  defp move(from, to, seconds),
    do: %{at: at(seconds), by: "pedro", kind: :state, detail: %{from: from, to: to}, reason: nil}

  defp work(history, fields) do
    struct!(
      %Work{
        id: "w1",
        area: "projects",
        title: "Draft",
        author: "marta",
        created_at: at(0),
        history: history
      },
      fields
    )
  end

  defp done(seconds, history) do
    last = List.last(history)
    state = if last, do: last.detail.to, else: :open
    {step(closed_at: at(seconds), outcome: :done), work(history, state: state)}
  end

  # the visit of the step at `index`, the steps of work "w1" having `work`
  defp visit(c, index, work, now),
    do: c |> PhaseTiming.visits(%{"w1" => work}, now) |> Enum.at(index)

  defp timing({step, work}, now \\ 100_000), do: visit(a_case([step]), 0, work, at(now))

  test "WF80 a work taken, given back, taken again, blocked and unblocked adds each stretch to its state" do
    history = [
      %{at: at(0), by: "marta", kind: :created, detail: %{}, reason: nil},
      move(:open, :in_progress, 100),
      move(:in_progress, :open, 130),
      move(:open, :in_progress, 190),
      move(:in_progress, :blocked, 200),
      move(:blocked, :in_progress, 260),
      move(:in_progress, :done, 300)
    ]

    v = timing(done(300, history))

    # waiting 100 + 60, in progress 30 + 10 + 40, blocked 60
    assert v.split == %{waiting: 160, in_progress: 80, blocked: 60}
    assert v.seconds == 300
    assert v.seconds == v.split.waiting + v.split.in_progress + v.split.blocked
    assert v.category == :done
    assert v.blocked?
    refute v.late?
  end

  test "WF80 a work closed without being taken counts in the total and not in the split" do
    v = timing(done(500, [move(:open, :done, 500)]))

    assert v.seconds == 500
    assert v.split == :untaken
    refute v.blocked?
  end

  test "WF80 a phase taken before the visit began counts from the start of the visit" do
    history = [move(:open, :in_progress, -50), move(:in_progress, :done, 100)]
    v = timing(done(100, history))

    assert v.split == %{waiting: 0, in_progress: 100, blocked: 0}
    assert v.seconds == 100
  end

  test "WF80 notes and other entries in the history of the work are no state of it" do
    history = [
      move(:open, :in_progress, 40),
      %{at: at(50), by: "pedro", kind: :note, detail: %{note_id: "n1"}, reason: nil},
      %{at: at(60), by: "pedro", kind: :something_new, detail: nil, reason: nil},
      move(:in_progress, :done, 100)
    ]

    assert timing(done(100, history)).split == %{waiting: 40, in_progress: 60, blocked: 0}
  end

  test "WF80 entries with the same instant keep their order and entries out of order are put in order" do
    same = [
      move(:open, :in_progress, 10),
      move(:in_progress, :blocked, 70),
      move(:blocked, :obsolete, 70)
    ]

    v = timing({step(closed_at: at(70), outcome: :blocked), work(same, state: :obsolete)})
    assert v.split == %{waiting: 10, in_progress: 60, blocked: 0}
    assert v.category == :blocked
    assert v.blocked?

    shuffled = [move(:in_progress, :done, 100), move(:open, :in_progress, 30)]

    assert timing({step(closed_at: at(100), outcome: :done), work(shuffled, state: :done)}).split ==
             %{waiting: 30, in_progress: 70, blocked: 0}
  end

  test "WF80 an incomplete, broken or missing history is not told, never guessed" do
    incomplete = [move(:in_progress, :done, 100)]
    malformed = [%{at: nil, by: "x", kind: :state, detail: %{to: :done}, reason: nil}]

    for {history, state} <- [
          {incomplete, :done},
          {malformed, :done},
          {[], :done},
          {nil, :done},
          {[], :in_progress}
        ] do
      v = timing({step(closed_at: at(100), outcome: :done), work(history, state: state)})
      assert v.split == :unknown, inspect(history)
      assert v.seconds == 100
    end

    purged = timing({step(closed_at: at(100), outcome: :done), nil})
    assert purged.split == :unknown
    assert purged.seconds == 100
    assert purged.category == :done
    refute purged.blocked?
    refute purged.late?
  end

  # the step is closed by the case, which reads the clock again after the work is closed
  test "WF80 a close written an instant before the step ends counts at the end of the visit" do
    ms = &DateTime.add(@t0, &1, :millisecond)
    closing = fn from, to, at -> %{move(from, to, 0) | at: ms.(at)} end
    taken = closing.(:open, :in_progress, 2_000)

    for {history, split} <- [
          {[taken, closing.(:in_progress, :done, 4_999)],
           %{waiting: 2, in_progress: 3, blocked: 0}},
          {[closing.(:open, :done, 4_999)], :untaken}
        ] do
      step = step(closed_at: ms.(5_001), outcome: :done)
      v = timing({step, work(history, state: :done)})

      assert v.seconds == 5
      assert v.split == split
    end
  end

  test "WF80 a work closed more than a minute away from the end of its visit is not told" do
    for {closed, step_closed, told?} <- [
          {940, 1_000, true},
          {939, 1_000, false},
          {10, 1_000, false},
          {1_061, 1_000, false}
        ] do
      history = [move(:open, :in_progress, 5), move(:in_progress, :done, closed)]
      v = timing({step(closed_at: at(step_closed), outcome: :done), work(history, state: :done)})

      expected =
        if told?, do: %{waiting: 5, in_progress: 995, blocked: 0}, else: :unknown

      assert v.split == expected, "closed at #{closed}"
    end
  end

  test "WF80 a visit whose times cannot be read is unreadable and has no time" do
    for fields <- [
          [closed_at: at(-10), outcome: :done],
          [closed_at: at(10), outcome: nil],
          [opened_at: nil, closed_at: at(10), outcome: :done]
        ] do
      v = timing({step(fields), nil})
      assert v.category == :unreadable, inspect(fields)
      assert v.seconds == nil
    end

    # an open step that is not the last one of its case is not the current phase
    stray = visit(a_case([step([]), step(work_id: "w2")]), 0, nil, at(10))
    assert stray.category == :unreadable
  end

  test "WF80 the phase of a cancelled case is neither open nor finished, and an open one counts to now" do
    cancelled = a_case([step([])], state: :cancelled, ended_at: at(40))
    v = visit(cancelled, 0, nil, at(1_000))
    assert {v.category, v.seconds, v.ended_at} == {:cancelled, 40, at(40)}

    open = visit(a_case([step([])]), 0, nil, at(1_000))
    assert {open.category, open.seconds, open.ended_at} == {:open, 1_000, nil}

    # a clock behind the one that wrote the step gives no negative age
    assert visit(a_case([step([])]), 0, nil, at(-5)).seconds == 0
  end

  test "WF80 a work late once or twice in a visit is one late visit" do
    once = work([move(:open, :done, 100)], state: :done, late_at: at(50))

    twice =
      work(
        [
          move(:open, :in_progress, 10),
          move(:in_progress, :open, 60),
          move(:open, :in_progress, 70),
          move(:in_progress, :done, 200)
        ],
        state: :done,
        late_at: at(50),
        expected_at: at(120),
        closed_at: at(200)
      )

    for w <- [once, twice] do
      assert timing({step(closed_at: at(200), outcome: :done), w}).late? == true
    end

    on_time =
      work([move(:open, :done, 100)], state: :done, expected_at: at(500), closed_at: at(100))

    refute timing({step(closed_at: at(100), outcome: :done), on_time}).late?
  end

  test "WF80 without its work, a block and a delay are read from the case, by name and earlier names" do
    entry = fn kind, phase, seconds ->
      %{at: at(seconds), by: "x", kind: kind, detail: %{phase: phase}}
    end

    history = [entry.(:blocked, "Old name", 20), entry.(:late, "Old name", 30)]
    renamed = step(phase: "New name", was: ["Old name"], closed_at: at(100), outcome: :done)
    v = visit(a_case([renamed], history: history), 0, nil, at(500))
    assert v.blocked?
    assert v.late?

    # another visit of the phase, later, takes nothing from those entries
    later =
      step(
        phase: "New name",
        was: ["Old name"],
        opened_at: at(200),
        closed_at: at(300),
        outcome: :done
      )

    v = visit(a_case([renamed, later], history: history), 1, nil, at(500))
    refute v.blocked?
    refute v.late?

    other = step(phase: "Other", closed_at: at(100), outcome: :done)
    refute visit(a_case([other], history: history), 0, nil, at(500)).blocked?
  end
end
