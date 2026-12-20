defmodule Tejente.Knowledge.WorkflowPhasesTest do
  @moduledoc "WF3 (ADR-080): the matrix of phases of a workflow template, validated pure, naming the phase."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Domain.Phases

  defp phase(name, fields \\ %{}) do
    Map.merge(
      %{
        name: name,
        responsible: %{role: "role:partner"},
        closes: "#{name} is done",
        work_title: "#{name} of {case}"
      },
      fields
    )
  end

  # every responsible exists but the ones called "ghost"
  defp known(%{person: id}), do: check(id)
  defp known(%{agent_of: id}), do: check(id)
  defp known(%{role: id}), do: check(id)

  defp check(id) when id in ["ghost", "role:ghost"], do: {:error, "#{id} does not exist"}
  defp check(_id), do: :ok

  defp validate(phases), do: Phases.validate(phases, &known/1)

  defp refused(phases) do
    assert {:error, %DomainError{code: :invalid_workflow, message: message}} = validate(phases)
    message
  end

  # the four phases of the agreed example: draft, review (yes/no), send, follow up
  defp proposal do
    [
      phase("Draft", %{next: "Review", responsible: %{agent_of: "marta"}}),
      phase("Review", %{
        branches: [%{answer: "yes", to: "Send"}, %{answer: "no", to: "Draft again"}],
        requires_approval: true
      }),
      phase("Draft again", %{next: "Send", blocked_exit: "Review"}),
      phase("Send", %{responsible: %{person: "marta"}, expected_time: "P2D"})
    ]
  end

  test "WF3 a valid matrix is kept in order, with defaults" do
    assert {:ok, [draft, review, again, send]} = validate(proposal())
    assert draft.name == "Draft"
    assert draft.next == "Review"
    assert draft.requires_approval == false
    assert review.branches == [%{answer: "yes", to: "Send"}, %{answer: "no", to: "Draft again"}]
    assert again.blocked_exit == "Review"
    assert send.next == nil and send.expected_time == "P2D"
  end

  test "WF3 a branch may end the workflow" do
    phases = [
      phase("Ask", %{branches: [%{answer: "yes", to: "Sign"}, %{answer: "no"}]}),
      phase("Sign")
    ]

    assert {:ok, [ask, _]} = validate(phases)
    assert [%{answer: "yes", to: "Sign"}, %{answer: "no"}] = ask.branches
  end

  test "WF3 an unknown phase is refused naming the phase that points at it" do
    for fields <- [
          %{next: "Nowhere"},
          %{branches: [%{answer: "yes", to: "Nowhere"}, %{answer: "no"}]},
          %{blocked_exit: "Nowhere"}
        ] do
      message = refused([phase("Draft", fields)])
      assert message =~ ~s(Phase "Draft")
      assert message =~ ~s(unknown phase "Nowhere")
    end
  end

  test "WF3 an unreachable phase is refused" do
    message = refused([phase("Draft"), phase("Orphan")])
    assert message =~ ~s(Phase "Orphan")
    assert message =~ "cannot be reached"
  end

  test "WF3 a cycle is refused" do
    message = refused([phase("A", %{next: "B"}), phase("B", %{next: "A"})])
    assert message =~ ~s(Phase "B")
    assert message =~ "cycle"

    assert refused([phase("A", %{next: "A"})]) =~ ~s(Phase "A")

    # through a branch too
    assert refused([
             phase("A", %{next: "B"}),
             phase("B", %{branches: [%{answer: "yes", to: "A"}, %{answer: "no"}]})
           ]) =~ "cycle"
  end

  test "WF3 a blocked exit may go back to an earlier phase, and only that closes a loop" do
    assert {:ok, _} =
             validate([phase("A", %{next: "B"}), phase("B", %{blocked_exit: "A"})])

    # to itself is not earlier
    message = refused([phase("A", %{blocked_exit: "A"})])
    assert message =~ ~s(Phase "A")
    assert message =~ "cycle"

    # two exits sideways that close a loop between themselves
    message =
      refused([
        phase("Start", %{branches: [%{answer: "yes", to: "L"}, %{answer: "no", to: "R"}]}),
        phase("L", %{blocked_exit: "R"}),
        phase("R", %{blocked_exit: "L"})
      ])

    assert message =~ "cycle"
  end

  test "WF3 a blocked exit may lead forward to a phase nothing else leads to" do
    assert {:ok, _} =
             validate([
               phase("A", %{next: "B", blocked_exit: "Escalate"}),
               phase("B"),
               phase("Escalate", %{next: "B"})
             ])
  end

  test "WF3 more than two branches are refused" do
    branches = for a <- ~w(yes no yes), do: %{answer: a, to: "B"}
    message = refused([phase("A", %{branches: branches}), phase("B")])
    assert message =~ ~s(Phase "A")
    assert message =~ "more than two branches"
  end

  test "WF3 a branch is one yes and one no" do
    for branches <- [
          [%{answer: "yes", to: "B"}],
          [%{answer: "yes", to: "B"}, %{answer: "yes"}],
          [%{answer: "maybe", to: "B"}, %{answer: "no"}]
        ] do
      assert refused([phase("A", %{branches: branches}), phase("B")]) =~ ~s(Phase "A")
    end

    assert refused([
             phase("A", %{next: "B", branches: [%{answer: "yes"}, %{answer: "no"}]}),
             phase("B")
           ]) =~ "next or branches"
  end

  test "WF3 a responsible that does not exist is refused" do
    for responsible <- [%{person: "ghost"}, %{agent_of: "ghost"}, %{role: "role:ghost"}] do
      message = refused([phase("Draft", %{responsible: responsible})])
      assert message =~ ~s(Phase "Draft")
      assert message =~ "does not exist"
    end
  end

  test "WF3 a phase names exactly one responsible" do
    for responsible <- [nil, %{}, %{person: "marta", role: "role:partner"}] do
      message = refused([phase("Draft", %{responsible: responsible})])
      assert message =~ ~s(Phase "Draft")
      assert message =~ "responsible"
    end
  end

  test "WF3 names, texts and times are checked" do
    assert refused([]) =~ "at least one phase"
    assert refused([phase("A", %{next: "A "}), phase("A")]) =~ ~s(Phase "A")
    assert refused([phase("A"), phase("A")]) =~ "twice"
    assert refused([phase(" ")]) =~ "Phase 1"
    assert refused([phase("A", %{closes: " "})]) =~ ~s(Phase "A": closes)
    assert refused([phase("A", %{work_title: nil})]) =~ ~s(Phase "A": workTitle)
    assert refused([phase("A", %{expected_time: "two days"})]) =~ ~s(Phase "A": expectedTime)
    assert refused(Enum.map(1..31, &phase("P#{&1}"))) =~ "at most 30"
  end

  test "WF25 onOverdue and blockedHandoff are kept, notify being the default" do
    assert {:ok, [a, b]} =
             validate([
               phase("A", %{expected_time: "P1D", on_overdue: "reopen", next: "B"}),
               phase("B", %{
                 expected_time: "P1D",
                 on_overdue: "notify",
                 blocked_handoff: %{role: "role:partner"}
               })
             ])

    assert a.on_overdue == "reopen"
    assert b.on_overdue == nil
    assert b.blocked_handoff == %{role: "role:partner"}
  end

  test "WF25 refusals name the phase" do
    for fields <- [
          %{on_overdue: "reopen"},
          %{expected_time: "P1D", on_overdue: "later"},
          %{expected_time: "P1D", on_overdue: "reopen", responsible: %{person: "marta"}},
          %{blocked_handoff: %{person: "ghost"}},
          %{blocked_handoff: %{person: "marta", role: "role:partner"}},
          %{blocked_handoff: %{}},
          %{blocked_handoff: %{agent_of: "marta"}},
          %{blocked_handoff: %{person: "marta"}, blocked_exit: "B", next: "B"}
        ] do
      extra = if fields[:next], do: [phase("B")], else: []
      assert refused([phase("A", fields) | extra]) =~ ~s(Phase "A")
    end
  end
end
