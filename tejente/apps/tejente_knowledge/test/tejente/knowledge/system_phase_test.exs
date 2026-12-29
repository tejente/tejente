defmodule Tejente.Knowledge.SystemPhaseTest do
  # XP (SPRINT-150, ADR-143): a phase of a workflow done by an external system.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.NoticesWorld, only: [key: 1, propose: 2, start!: 1]
  import Tejente.Knowledge.Test.SystemPhaseWorld

  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Work.Application, as: Works

  setup do
    %{w: world()}
  end

  defp refused(w, phases) do
    {:error, error} = propose(w, %{phases: phases})
    error
  end

  describe "the responsible of a phase" do
    test "XP1 a system available in the area is a responsible", %{w: w} do
      assert {:ok, _} = propose(w, %{phases: phases()})
    end

    test "XP1 an unknown, pending, disabled or not allowed system is refused alike, with those there are",
         %{w: w} do
      Tejente.Knowledge.Test.NoticesWorld.system!(w, "extsys_p", pending: true)
      Tejente.Knowledge.Test.NoticesWorld.system!(w, "extsys_d", disabled: true)
      Tejente.Knowledge.Test.NoticesWorld.system!(w, "extsys_f", areas: ["finance"])

      messages =
        for id <- ["extsys_x", "extsys_p", "extsys_d", "extsys_f"] do
          error = refused(w, [phase("build", %{system: id})])
          assert error.code == :invalid_workflow
          assert error.message =~ "extsys_a (Builder)"
          String.replace(error.message, id, "ID")
        end

      assert [_] = Enum.uniq(messages)
    end

    test "XP1 a system goes alone and is never who a blocked phase hands to", %{w: w} do
      assert refused(w, [phase("build", %{system: "extsys_a", person: "pedro"})]).message =~
               "exactly one of person, agentOf, role or system"

      handoff = %{blocked_handoff: %{system: "extsys_a"}}

      assert refused(w, [phase("build", %{person: "pedro"}, handoff)]).message =~
               "blockedHandoff is exactly one of person or role"

      reopen = %{expected_time: "P1D", on_overdue: "reopen"}

      assert refused(w, [phase("build", %{system: "extsys_a"}, reopen)]).message =~
               "only for a phase of a role"
    end
  end

  describe "the work of the phase" do
    setup %{w: w} do
      delivery!(w)
      started = start!(w)
      %{started: started, id: to_system!(w, started)}
    end

    test "XP2 is assigned to nobody and says which system has it", %{w: w, id: id, started: s} do
      work = work!(w, id)
      assert work.state == :open
      assert work.assignees == []
      assert work[:role] == nil
      assert work.system == %{id: "extsys_a", name: "Builder"}

      found = case!(w, s.case_id)
      assert found.waits_for == %{system: %{id: "extsys_a", name: "Builder"}}
      assert [_, %{phase: "build", system: %{name: "Builder"}}] = found.steps
    end

    test "XP2 is nobody's pending work and is not searched as unassigned", %{w: w, id: id} do
      for who <- ["pedro", "marta"] do
        opts = Map.put(key(who), :permissions, ["knowledge.work.read"])

        {:ok, %{totals: totals}} =
          Tejente.Knowledge.Pending.Application.Pending.run(w.d, who, %{types: [:work]}, opts)

        assert totals.total == 0
      end

      {:ok, %{works: found}} = Works.Search.run(w.d, "marta", %{unassigned: true})
      refute Enum.any?(found, &(&1.id == id))
    end

    test "XP2 a key that starts it holds no lease", %{w: w, id: id} do
      cmd = %{request_id: Fixture.req(), id: id, state: :in_progress}
      {:ok, _} = Works.Update.run(w.d, "marta", cmd, key("marta"))
      assert work!(w, id)[:claim] == nil
    end

    test "XP2 the owner of the area closes it by hand and the case goes on", %{w: w, id: id} do
      assert {:ok, %{case: %{phase: "review", next_work_id: next}}} = close(w, "marta", id)
      assert work!(w, next)[:system] == nil
    end

    test "XP2 given to somebody by hand it stops being of the system", %{w: w, id: id} do
      cmd = %{request_id: Fixture.req(), id: id, assign: ["pedro"]}
      {:ok, _} = Works.Update.run(w.d, "marta", cmd, key("marta"))
      work = work!(w, id)
      assert work.assignees == ["pedro"]
      assert work[:system] == nil

      cmd = %{request_id: Fixture.req(), id: id, unassign: ["pedro"]}
      {:ok, _} = Works.Update.run(w.d, "marta", cmd, key("marta"))
      assert work!(w, id)[:system] == nil
    end
  end

  describe "a system that is not available when the case reaches the phase" do
    test "XP2 leaves the case stalled", %{w: w} do
      delivery!(w)
      started = start!(w)
      Tejente.Knowledge.Test.NoticesWorld.system!(w, "extsys_a", disabled: true)

      assert {:ok, %{case: %{stalled: %{reason: reason}}}} = close(w, "pedro", started.work_id)
      assert reason =~ "extsys_a"
      assert case!(w, started.case_id).phase == "plan"
    end
  end

  describe "case-upgrade" do
    defp upgraded!(w, workflow, second) do
      phases = [
        phase("plan", %{person: "pedro"}, %{next: "build"}),
        phase("build", second, %{next: "review"}),
        phase("review", %{person: "pedro"})
      ]

      {:ok, revised} =
        Tejente.Knowledge.Test.NoticesWorld.revise(w, workflow.workflow_id, %{phases: phases})

      Tejente.Knowledge.Test.NoticesWorld.approve!(w, revised.version_id)
    end

    defp upgrade!(w, case_id) do
      cmd = %{request_id: Fixture.req(), id: case_id}

      {:ok, result} =
        Tejente.Knowledge.Cases.Application.Upgrade.run(w.d, "marta", cmd, key("marta"))

      result
    end

    defp at_build(w, second) do
      workflow =
        delivery!(w, %{phases: phases() |> List.update_at(1, &%{&1 | responsible: second})})

      started = start!(w)
      {workflow, started, to_system!(w, started)}
    end

    test "XP14 an untouched work of a person goes to the system, with no handoff", %{w: w} do
      {workflow, started, id} = at_build(w, %{person: "pedro"})
      upgraded!(w, workflow, %{system: "extsys_a"})

      result = upgrade!(w, started.case_id)
      assert result.handed_to == "extsys_a"
      assert result.handoffs == []

      work = work!(w, id)
      assert work.assignees == []
      assert work.system.id == "extsys_a"
    end

    test "XP14 an untouched work of a system goes to another system or to a person", %{w: w} do
      {workflow, started, id} = at_build(w, %{system: "extsys_a"})
      upgraded!(w, workflow, %{system: "extsys_b"})
      assert upgrade!(w, started.case_id).handed_to == "extsys_b"
      assert work!(w, id).system.id == "extsys_b"

      upgraded!(w, workflow, %{person: "pedro"})
      assert upgrade!(w, started.case_id).handed_to == "pedro"
      assert work!(w, id).assignees == ["pedro"]
      assert work!(w, id)[:system] == nil
    end

    test "XP14 a work of a system that somebody started stays with it", %{w: w} do
      {workflow, started, id} = at_build(w, %{system: "extsys_a"})
      cmd = %{request_id: Fixture.req(), id: id, state: :in_progress}
      {:ok, _} = Works.Update.run(w.d, "marta", cmd, key("marta"))
      upgraded!(w, workflow, %{person: "pedro"})

      refute upgrade!(w, started.case_id)[:handed_to]
      assert work!(w, id).system.id == "extsys_a"
    end

    test "XP14 a system that is not available refuses the upgrade", %{w: w} do
      {workflow, started, id} = at_build(w, %{person: "pedro"})
      upgraded!(w, workflow, %{system: "extsys_a"})
      Tejente.Knowledge.Test.NoticesWorld.system!(w, "extsys_a", disabled: true)

      cmd = %{request_id: Fixture.req(), id: started.case_id}

      assert {:error, %{code: :responsible_unavailable}} =
               Tejente.Knowledge.Cases.Application.Upgrade.run(w.d, "marta", cmd, key("marta"))

      assert work!(w, id).assignees == ["pedro"]
    end
  end
end
