defmodule Tejente.Knowledge.CaseUpgradeRuleTest do
  @moduledoc "WF56, WF57, WF59 (ADR-131): the pure rules of moving a case to another version."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Domain.{Phase, WorkflowVersion}

  @at ~U[2026-12-19 10:00:00Z]

  defp version(number, names) do
    %WorkflowVersion{
      id: "wfv_#{number}",
      workflow_id: "workflow_1",
      area: "sales",
      number: number,
      name: "Offers",
      author: "pedro",
      created_at: @at,
      phases:
        Enum.map(names, fn name ->
          %Phase{name: name, responsible: %{person: "pedro"}, closes: "c", work_title: "t"}
        end)
    }
  end

  defp a_case do
    Case.start(%{
      id: "case_1",
      area: "sales",
      workflow_id: "workflow_1",
      version_id: "wfv_1",
      version: 1,
      name: "Acme",
      author: "marta",
      at: @at
    })
    |> Case.open_step("Draft", "work_1", "marta", @at)
  end

  describe "a case" do
    test "WF56 takes the version and says so in its history" do
      {:ok, c} = Case.upgrade(a_case(), version(2, ["Draft", "Send"]), nil, "marta", @at)

      assert %{version_id: "wfv_2", version: 2, phase: "Draft"} = c

      assert %{kind: :upgraded, by: "marta", detail: detail} = List.last(c.history)
      assert detail == %{from: 1, to: 2}
    end

    test "WF56 on the version that rules is already current" do
      assert :already_current = Case.upgrade(a_case(), version(1, ["Draft"]), nil, "marta", @at)
    end

    test "WF59 renames the current step, and counts the next visit of the new name from it" do
      {:ok, c} = Case.upgrade(a_case(), version(2, ["Write"]), "Write", "marta", @at)

      assert %{phase: "Write", steps: [%{phase: "Write", visit: 1, work_id: "work_1"}]} = c
      assert %{detail: %{phase_from: "Draft", phase_to: "Write"}} = List.last(c.history)
      assert Case.next_visit(c, "Write") == 2
      # the old name has had a visit: it is not numbered again
      assert Case.next_visit(c, "Draft") == 2
    end

    test "WF59 the steps already done keep their name" do
      c =
        a_case()
        |> Case.close_step("work_1", %{outcome: :done, by: "pedro"}, @at)
        |> Case.open_step("Review", "work_2", "pedro", @at)

      {:ok, c} = Case.upgrade(c, version(2, ["Draft", "Check"]), "Check", "marta", @at)
      assert ["Draft", "Check"] = Enum.map(c.steps, & &1.phase)
    end

    test "WF59 a stalled case renames the phase nobody could do" do
      c =
        a_case()
        |> Case.close_step("work_1", %{outcome: :done, by: "pedro"}, @at)
        |> Case.stall("Review", "nobody", "pedro", @at)

      {:ok, c} = Case.upgrade(c, version(2, ["Draft", "Check"]), "Check", "marta", @at)

      assert c.stalled.phase == "Check"
      assert ["Draft"] = Enum.map(c.steps, & &1.phase)
      assert {:ok, "Check", _} = Case.stuck_phase(c)
    end

    test "WF59 refuses a gone phase without an equivalent, and one the version lacks" do
      assert {:error, %{code: :phase_gone}} =
               Case.upgrade(a_case(), version(2, ["Write"]), nil, "marta", @at)

      assert {:error, %{code: :invalid_input}} =
               Case.upgrade(a_case(), version(2, ["Write"]), "Other", "marta", @at)
    end

    test "WF59 refuses phase while the current name still exists" do
      assert {:error, %{code: :invalid_input}} =
               Case.upgrade(a_case(), version(2, ["Draft", "Write"]), "Write", "marta", @at)
    end

    test "WF56 a done or cancelled case is final" do
      done = Case.finish(a_case(), "pedro", @at)
      {:ok, cancelled} = Case.cancel(a_case(), "marta", "No.", @at)

      for c <- [done, cancelled],
          do:
            assert(
              {:error, %{code: :invalid_transition}} =
                Case.upgrade(c, version(2, ["Draft"]), nil, "marta", @at)
            )
    end
  end

  describe "the open work" do
    defp work(fields),
      do:
        Work.create(
          Map.merge(
            %{id: "work_1", area: "sales", title: "Draft", author: "marta", at: @at},
            fields
          )
        )

    defp person_work, do: work(%{assignees: ["pedro"], case_id: "case_1", phase: "Draft"})
    defp role_work, do: work(%{role: "role:lead", case_id: "case_1", phase: "Draft"})

    test "WF57 is untouched while open, untaken and with who the phase names" do
      assert Work.untouched?(person_work(), %{person: "pedro"})
      assert Work.untouched?(person_work(), %{agent_of: "pedro"})
      assert Work.untouched?(role_work(), %{role: "role:lead"})
      refute Work.untouched?(person_work(), %{person: "ana"})
      refute Work.untouched?(person_work(), %{role: "role:lead"})
      refute Work.untouched?(role_work(), %{person: "pedro"})
    end

    test "WF57 taken or blocked work is not untouched" do
      {:ok, taken} = Work.move(person_work(), :in_progress, "pedro", @at, nil)
      {:ok, blocked} = Work.move(taken, :blocked, "pedro", @at, "Stuck.")
      refute Work.untouched?(taken, %{person: "pedro"})
      refute Work.untouched?(blocked, %{person: "pedro"})

      role = Work.take_role(role_work(), "lead", @at)
      {:ok, started} = Work.move(role, :in_progress, "lead", @at, nil)
      refute Work.untouched?(started, %{role: "role:lead"})

      # given back to the role, nobody has it again
      {:ok, back} = Work.move(started, :open, "lead", @at, nil)
      assert Work.untouched?(back, %{role: "role:lead"})
    end

    test "WF57 work reassigned by hand is not untouched, even back to the same person" do
      {work, _} = Work.unassign(person_work(), ["pedro"], "marta", @at)
      {work, _} = Work.assign(work, ["pedro"], "marta", @at)
      refute Work.untouched?(work, %{person: "pedro"})

      {work, true} =
        Work.set_agent(person_work(), "pedro", %{id: "k1", name: "bot"}, "pedro", @at)

      refute Work.untouched?(work, %{person: "pedro"})

      {role, _} = Work.assign(role_work(), ["lead"], "marta", @at)
      {role, _} = Work.unassign(role, ["lead"], "marta", @at)
      refute Work.untouched?(role, %{role: "role:lead"})
    end

    test "WF58 handed over by an upgrade it is still untouched, person to role and back" do
      to_role = Work.hand_over(person_work(), {:role, "role:lead"}, "marta", @at)
      assert %{role: "role:lead", assignees: [], title: "Draft"} = to_role
      assert Work.untouched?(to_role, %{role: "role:lead"})

      to_person = Work.hand_over(to_role, {:assignee, "ana"}, "marta", @at)
      assert %{role: nil, assignees: [%{id: "ana", by: "marta"}]} = to_person
      assert Work.untouched?(to_person, %{person: "ana"})

      {work, _} = Work.assign(to_person, ["pedro"], "marta", @at)
      {work, _} = Work.unassign(work, ["pedro"], "marta", @at)
      refute Work.untouched?(work, %{person: "ana"})

      assert %{kind: :handed_over, detail: %{from: ["pedro"], to: ["role:lead"]}} =
               List.last(to_role.history)
    end
  end
end
