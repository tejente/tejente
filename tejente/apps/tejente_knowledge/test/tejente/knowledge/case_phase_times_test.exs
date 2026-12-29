defmodule Tejente.Knowledge.CasePhaseTimesTest do
  @moduledoc "WF79–WF85 (ADR-082): workflow phase-times over cases run phase by phase."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.{
    Cancel,
    PhaseTimes,
    Resume,
    Start,
    SweepLate,
    Upgrade
  }

  alias Tejente.Knowledge.Cases.Domain.PhaseTiming
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env}
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.{Archive, Propose, Revise}

  # a clock that moves on 370 ms every time it is read, as a real one moves between two reads
  defmodule TickingClock do
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.Clock

    @impl true
    def now(scope) do
      Env.update(scope.handle, &%{&1 | clock: DateTime.add(&1.clock, 370, :millisecond)})
      Env.get(scope.handle, & &1.clock)
    end
  end

  @t0 ~U[2026-06-01 09:00:00Z]
  defp at(seconds), do: DateTime.add(@t0, seconds, :second)

  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    w = Fixture.setup(areas: Fixture.areas() ++ [secret], actors: Fixture.actors())
    clock(w, 0)
  end

  defp clock(w, seconds) do
    Clock.set(w.env, at(seconds))
    w
  end

  defp phase(name, extra),
    do:
      Map.merge(
        %{
          name: name,
          responsible: %{agent_of: "pedro"},
          closes: "c",
          work_title: "#{name} {case}"
        },
        extra
      )

  defp phases,
    do: [phase("Plan", %{next: "Build"}), phase("Build", %{blocked_exit: "Plan"})]

  defp workflow!(w, area \\ "projects", phases \\ phases()) do
    {:ok, created} =
      Propose.run(w.d, "marta", %{request_id: req(), area: area, name: "P", phases: phases})

    approve!(w, created.version_id)
    created
  end

  defp approve!(w, id) do
    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [id], action: :approve})
  end

  defp revise!(w, workflow, phases) do
    {:ok, revised} =
      Revise.run(w.d, "marta", %{request_id: req(), id: workflow.workflow_id, phases: phases})

    approve!(w, revised.version_id)
    revised.version_id
  end

  defp start!(w, area \\ "projects", name \\ "Acme Corp") do
    {:ok, started} = Start.run(w.d, "marta", %{request_id: req(), area: area, name: name})
    started
  end

  defp key(id), do: %{key: id, key_id: id, available: [id]}

  defp close!(w, work_id, outcome \\ :done) do
    cmd = %{request_id: req(), id: work_id, outcome: outcome, reason: "Ready."}
    {:ok, result} = Works.Close.run(w.d, "pedro", cmd, key("pedro"))
    result
  end

  defp move!(w, work_id, state) do
    cmd = %{request_id: req(), id: work_id, state: state, reason: "Because."}
    {:ok, result} = Works.Update.run(w.d, "pedro", cmd, key("pedro"))
    result
  end

  defp times(w, who, cmd) do
    {:ok, result} = PhaseTimes.run(w.d, who, cmd)
    result
  end

  defp refused(w, who, cmd, opts \\ %{}) do
    assert {:error, error} = PhaseTimes.run(w.d, who, cmd, opts)
    error
  end

  defp by_name(result, name), do: Enum.find(result.phases, &(&1.phase == name))

  test "WF81 a case that goes back by a blocked exit counts one block and a second visit" do
    w = world()
    wf = workflow!(w)
    started = start!(w)
    built = close!(clock(w, 10), started.work_id).case.next_work_id
    move!(clock(w, 20), built, :in_progress)
    again = move!(clock(w, 30), built, :blocked).case.next_work_id
    built_again = close!(clock(w, 40), again).case.next_work_id
    close!(clock(w, 50), built_again)

    result = times(clock(w, 60), "marta", %{id: wf.workflow_id})

    assert %{visits: 2, again: 1, blocked: 0} = by_name(result, "Plan")
    assert %{visits: 2, again: 1, blocked: 1} = by_name(result, "Build")
    assert %{done: 1, open: 0} = result.cases
  end

  test "WF81 a resume counts a second visit and no block, and the rejected visit stays apart" do
    w = world()
    wf = workflow!(w)
    started = start!(w)
    close!(clock(w, 10), started.work_id, :rejected)

    assert %{open: 1, stuck: 1} = times(w, "marta", %{id: wf.workflow_id}).cases

    {:ok, resumed} =
      Resume.run(clock(w, 20).d, "marta", %{request_id: req(), id: started.case_id}, key("marta"))

    close!(clock(w, 30), resumed.work_id)
    plan = by_name(times(w, "marta", %{id: wf.workflow_id}), "Plan")

    assert %{visits: 1, again: 1, blocked: 0, rejected: 1} = plan
  end

  test "WF81 the phase a cancelled case was on is neither open nor finished" do
    w = world()
    wf = workflow!(w)
    started = start!(w)

    {:ok, _} =
      Cancel.run(clock(w, 10).d, "marta", %{request_id: req(), id: started.case_id, reason: "No."})

    result = times(w, "marta", %{id: wf.workflow_id})

    assert %{visits: 0, cancelled: 1, obsolete: 0, open: %{count: 0}} = by_name(result, "Plan")
    assert %{cancelled: 1, done: 0, open: 0} = result.cases
  end

  test "WF80 with a clock that moves at every read, no visit closed through the use cases is unknown" do
    w = world()
    wf = workflow!(w, "projects", [phase("Plan", %{})])
    w = %{w | d: %{w.d | clock: TickingClock}}

    for n <- 1..100 do
      started = start!(w)

      # every third one is closed without being taken, every other one is blocked on the way
      if rem(n, 3) != 0 do
        move!(w, started.work_id, :in_progress)

        if rem(n, 2) == 0 do
          move!(w, started.work_id, :blocked)
          move!(w, started.work_id, :in_progress)
        end
      end

      close!(w, started.work_id)
    end

    plan = by_name(times(w, "marta", %{id: wf.workflow_id}), "Plan")
    assert %{visits: 100, unknown: 0, taken: 67, untaken: 33} = plan

    works = Map.new(w.d.work.list(w.d.scope, %{}), &{&1.id, &1})
    now = TickingClock.now(w.d.scope)

    for c <- w.d.cases.list(w.d.scope, %{}),
        %{split: %{} = split} = v <- PhaseTiming.visits(c, works, now) do
      assert split.waiting + split.in_progress + split.blocked == v.seconds
    end
  end

  test "WF81 the times by state are those of the works as they were taken, blocked and closed" do
    w = world()
    wf = workflow!(w, "projects", [phase("Plan", %{})])

    for n <- 0..4 do
      base = n * 1_000
      started = start!(clock(w, base))
      move!(clock(w, base + 100), started.work_id, :in_progress)
      move!(clock(w, base + 130), started.work_id, :blocked)
      move!(clock(w, base + 150), started.work_id, :in_progress)
      close!(clock(w, base + 160), started.work_id)
    end

    assert %{
             visits: 5,
             taken: 5,
             blocked: 5,
             median_seconds: 160,
             waiting_median_seconds: 100,
             in_progress_median_seconds: 40,
             blocked_median_seconds: 20
           } = by_name(times(clock(w, 10_000), "marta", %{id: wf.workflow_id}), "Plan")
  end

  test "WF81 a work the sweep told late counts as a late visit, also when the work is gone" do
    w = world()
    wf = workflow!(w, "projects", [phase("Plan", %{expected_time: "P1D"})])
    day = 86_400

    late = start!(w)
    on_time = start!(w)
    move!(clock(w, 10), late.work_id, :in_progress)
    move!(w, on_time.work_id, :in_progress)
    close!(clock(w, 20), on_time.work_id)

    assert {:ok, %{late: [told]}} = SweepLate.run(clock(w, 2 * day).d)
    assert told == late.work_id
    close!(clock(w, 2 * day + 10), late.work_id)

    plan = fn -> by_name(times(w, "marta", %{id: wf.workflow_id}), "Plan") end
    assert %{visits: 2, late: 1} = plan.()

    lose_work(w, late.case_id)
    assert %{visits: 2, late: 1, unknown: 1} = plan.()
  end

  test "WF83 a phase renamed by an upgrade counts under its name and keeps its blocks, and version leaves one" do
    w = world()
    wf = workflow!(w, "projects", [phase("Plan", %{next: "Build"}), phase("Build", %{})])
    moved = start!(w)
    built = close!(clock(w, 10), moved.work_id).case.next_work_id
    move!(clock(w, 20), built, :in_progress)
    move!(clock(w, 30), built, :blocked)

    stays = start!(w, "projects", "Beta")

    revise!(clock(w, 40), wf, [phase("Plan", %{next: "Make"}), phase("Make", %{})])

    {:ok, _} =
      Upgrade.run(w.d, "marta", %{request_id: req(), id: moved.case_id, phase: "Make"})

    move!(clock(w, 50), built, :in_progress)
    close!(clock(w, 60), built)
    close!(clock(w, 70), stays.work_id)

    result = times(w, "marta", %{id: wf.workflow_id})

    assert %{visits: 1, blocked: 1} = by_name(result, "Make")
    assert result.versions == [1, 2]
    assert Enum.any?(result.notices, &(&1 =~ "versions 1, 2"))
    # the case left on version 1 is now on Build, which is gone from the approved one
    assert %{gone: true, visits: 0, open: %{count: 1}} = by_name(result, "Build")

    one = times(w, "marta", %{id: wf.workflow_id, version: 1})
    assert one.versions == [1]
    assert one.version == 1
    assert %{visits: 1} = by_name(one, "Plan")
    assert %{visits: 0} = by_name(one, "Make")
    assert %{gone: true, open: %{count: 1}} = by_name(one, "Build")

    two = times(w, "marta", %{id: wf.workflow_id, version: 2})
    assert %{visits: 1, blocked: 1} = by_name(two, "Make")
  end

  test "WF83 an unknown version is refused, one that waits too" do
    w = world()
    wf = workflow!(w)

    {:ok, _} =
      Revise.run(w.d, "marta", %{request_id: req(), id: wf.workflow_id, name: "Waits"})

    for version <- [2, 7, 0, -1, "1", 1.0, [1], Integer.pow(10, 30)] do
      error = refused(w, "marta", %{id: wf.workflow_id, version: version})
      assert error.code == :invalid_input, inspect(version)
    end

    assert {:ok, _} = PhaseTimes.run(w.d, "marta", %{id: wf.workflow_id, version: 1})

    # version 2 of another workflow says nothing of this one
    mine = [phase("Plan", %{responsible: %{person: "marta"}})]
    other = workflow!(w, "secret", mine)
    revise!(w, other, mine ++ [])
    assert refused(w, "marta", %{id: wf.workflow_id, version: 2}).code == :invalid_input
  end

  test "WF83 a workflow with no case answers zeros, and an archived one answers by its id" do
    w = world()
    wf = workflow!(w)

    result = times(w, "marta", %{area: "projects"})
    assert result.cases == %{done: 0, cancelled: 0, open: 0, stuck: 0}
    assert [%{phase: "Plan", visits: 0}, %{phase: "Build", visits: 0}] = result.phases
    assert result.versions == []

    {:ok, _} =
      Archive.run(w.d, "marta", %{request_id: req(), id: wf.workflow_id, reason: "Old."})

    assert [%{phase: "Plan"}, _] = times(w, "marta", %{id: wf.workflow_id}).phases
    assert refused(w, "marta", %{area: "projects"}).code == :not_found
  end

  test "WF79 the period is the last 90 days unless given, and the answer says it" do
    w = world()
    wf = workflow!(w)
    day = 86_400
    now = at(100 * day)
    clock(w, 100 * day)

    assert times(w, "marta", %{id: wf.workflow_id}).period == %{since: at(10 * day), until: now}

    assert times(w, "marta", %{id: wf.workflow_id, since: at(day)}).period ==
             %{since: at(day), until: now}

    assert times(w, "marta", %{id: wf.workflow_id, until: at(200 * day)}).period ==
             %{since: at(110 * day), until: at(200 * day)}

    assert times(w, "marta", %{
             id: wf.workflow_id,
             since: "2026-06-02T11:00:00+02:00",
             until: "2026-06-02T09:00:00Z"
           }).period == %{since: at(day), until: at(day)}
  end

  test "WF79 both bounds of the period are in, and what is open appears whatever the period" do
    w = world()
    wf = workflow!(w)
    started = start!(w)
    close!(clock(w, 100), started.work_id)
    clock(w, 1_000)

    plan = fn since, until ->
      by_name(times(w, "marta", %{id: wf.workflow_id, since: since, until: until}), "Plan").visits
    end

    assert plan.(at(100), at(100)) == 1
    assert plan.(at(101), at(200)) == 0
    assert plan.(at(0), at(99)) == 0
    # the same instant said with another offset
    assert plan.("2026-06-01T11:01:40+02:00", "2026-06-01T04:01:40-05:00") == 1

    result = times(w, "marta", %{id: wf.workflow_id, since: at(500), until: at(600)})
    assert %{open: %{count: 1, oldest_seconds: 900}} = by_name(result, "Build")
    assert result.cases.open == 1
  end

  test "WF79 a period or a workflow that cannot be read is refused, never raised" do
    w = world()
    wf = workflow!(w)
    id = wf.workflow_id

    for cmd <- [
          %{},
          %{id: id, area: "projects"},
          %{id: 5},
          %{area: ["projects"]},
          %{id: id, since: at(1), until: at(0)},
          %{id: id, since: at(10)},
          %{id: id, since: "yesterday"},
          %{id: id, since: "2026-06-01"},
          %{id: id, since: 5},
          %{id: id, until: %{}},
          %{id: id, until: "9999-12-31T23:59:59-12:00"},
          %{id: id, since: "-9999-01-01T00:00:00Z"}
        ] do
      assert refused(w, "marta", cmd).code == :invalid_input, inspect(cmd)
    end

    assert {:ok, _} = PhaseTimes.run(w.d, "marta", %{id: id, until: "0001-01-01T00:00:00Z"})
  end

  # every value of the answer, map keys included
  defp leaves(%DateTime{}), do: []

  defp leaves(map) when is_map(map),
    do: Enum.flat_map(map, fn {k, v} -> [to_string(k) | leaves(v)] end)

  defp leaves(list) when is_list(list), do: Enum.flat_map(list, &leaves/1)
  defp leaves(value), do: [to_string(value)]

  test "WF84 the answer holds no person, role, key, case or work" do
    w = world()
    wf = workflow!(w, "projects", [phase("Plan", %{responsible: %{role: "role:employee"}})])

    cases = for n <- 1..6, do: start!(clock(w, n), "projects", "Client #{n}")

    for {c, n} <- Enum.with_index(cases, 1), n < 6 do
      move!(clock(w, 100 + n), c.work_id, :in_progress)
      close!(clock(w, 200 + n), c.work_id)
    end

    result = times(clock(w, 500), "marta", %{id: wf.workflow_id})
    assert %{visits: 5, open: %{count: 1}} = by_name(result, "Plan")

    told = Enum.join(leaves(result), "\n")

    for secret <-
          ~w(marta pedro role: Client work_ case_ assignee author closed_by approved_by) ++
            Enum.flat_map(cases, &[&1.case_id, &1.work_id]) do
      refute told =~ secret, "#{secret} in #{told}"
    end
  end

  test "WF84 who does not see the area gets the answer of a workflow that is not there" do
    w = world()
    hidden = workflow!(w, "secret", [phase("Plan", %{responsible: %{person: "marta"}})])
    start!(w, "secret")

    by_id = refused(w, "pedro", %{id: hidden.workflow_id})
    missing = refused(w, "pedro", %{id: "workflow_nope"})
    assert {by_id.code, by_id.message =~ "not found"} == {missing.code, true}

    assert by_id.message ==
             String.replace(missing.message, "workflow_nope", hidden.workflow_id)

    assert refused(w, "pedro", %{area: "secret"}).code ==
             refused(w, "pedro", %{area: "nope"}).code

    assert {:ok, _} = PhaseTimes.run(w.d, "marta", %{id: hidden.workflow_id})
  end

  defp move_case(w, case_id, area) do
    w.d.uow.in_area(w.d.scope, "projects", fn tx ->
      c = w.d.cases.get(tx, case_id)
      :ok = w.d.cases.save(tx, %{c | area: area})
    end)
  end

  test "WF84 a case of an area the caller does not see is in no figure and in no limit" do
    w = world()
    wf = workflow!(w)
    start!(w)
    hidden = start!(w)
    move_case(w, hidden.case_id, "secret")

    assert %{open: 1} = times(w, "pedro", %{id: wf.workflow_id}).cases
    assert %{open: 2} = times(w, "marta", %{id: wf.workflow_id}).cases

    assert {:ok, _} = PhaseTimes.run(w.d, "pedro", %{id: wf.workflow_id}, %{max_cases: 1})

    assert refused(w, "marta", %{id: wf.workflow_id}, %{max_cases: 1}).code == :invalid_input
  end

  # the step of the case names a work that is not there
  defp lose_work(w, case_id) do
    w.d.uow.in_area(w.d.scope, "projects", fn tx ->
      c = w.d.cases.get(tx, case_id)
      [first | rest] = c.steps
      :ok = w.d.cases.save(tx, %{c | steps: [%{first | work_id: "work_gone"} | rest]})
    end)
  end

  test "WF80 a case whose work is gone is counted and its split is not told" do
    w = world()
    wf = workflow!(w)
    started = start!(w)
    close!(clock(w, 10), started.work_id)
    lose_work(w, started.case_id)

    assert %{visits: 1, unknown: 1, taken: 0, untaken: 0} =
             by_name(times(w, "marta", %{id: wf.workflow_id}), "Plan")
  end

  test "WF85 beyond 2,000 cases the call is refused asking for a shorter period" do
    w = world()
    wf = workflow!(w)

    seed = fn ids ->
      w.d.uow.in_area(w.d.scope, "projects", fn tx ->
        for n <- ids do
          c =
            Helpers.stored_case("case_#{n}",
              area: "projects",
              workflow_id: wf.workflow_id,
              state: :done,
              ended_at: @t0,
              created_at: @t0
            )

          :ok = w.d.cases.save(tx, c)
        end
      end)
    end

    seed.(1..2_000)
    assert %{done: 2_000} = times(w, "marta", %{id: wf.workflow_id}).cases

    seed.([2_001])
    error = refused(w, "marta", %{id: wf.workflow_id})
    assert error.code == :invalid_input
    assert error.message =~ "2000 cases"
    assert error.message =~ "shorter period"
    assert error.message =~ "every open case counts, whatever the period"
    assert error.message =~ "version"

    # open cases alone reach it, however short the period
    w.d.uow.in_area(w.d.scope, "projects", fn tx ->
      for n <- 1..2_001 do
        c = w.d.cases.get(tx, "case_#{n}")
        :ok = w.d.cases.save(tx, %{c | state: :open, ended_at: nil})
      end

      :ok
    end)

    assert refused(w, "marta", %{id: wf.workflow_id, since: at(0), until: at(0)}).message =~
             "every open case counts"
  end
end
