defmodule Tejente.Knowledge.CaseFlowTest do
  @moduledoc "WF13, WF14 (ADR-081): which phase follows, a pure function of the phases, the outcome and the branch."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Cases.Domain.Flow
  alias Tejente.Knowledge.Workflows.Domain.Phase

  defp phase(name, extra),
    do:
      struct!(
        Phase,
        [name: name, responsible: %{person: "marta"}, closes: "c", work_title: "t"] ++ extra
      )

  defp phases,
    do: [
      phase("Draft", next: "Review"),
      phase("Review", branches: [%{answer: "yes", to: "Send"}, %{answer: "no"}]),
      phase("Send", [])
    ]

  test "WF13 done goes to the next phase, and the last one ends the case" do
    assert {:ok, {:phase, %Phase{name: "Review"}}} = Flow.next(phases(), "Draft", :done, nil)
    assert {:ok, :end} = Flow.next(phases(), "Send", :done, nil)
  end

  test "WF13 rejected and obsolete leave the case where it is" do
    for outcome <- [:rejected, :obsolete], name <- ["Draft", "Review", "Send"] do
      assert {:ok, :stay} = Flow.next(phases(), name, outcome, nil)
    end
  end

  test "WF14 a branch chooses the next phase, and one without `to` ends the case" do
    assert {:ok, {:phase, %Phase{name: "Send"}}} = Flow.next(phases(), "Review", :done, "yes")
    assert {:ok, :end} = Flow.next(phases(), "Review", :done, "no")
  end

  test "WF14 a branch is needed where there are branches, and refused elsewhere" do
    assert {:error, %{code: :branch_required}} = Flow.next(phases(), "Review", :done, nil)
    assert {:error, %{code: :branch_required}} = Flow.next(phases(), "Review", :done, "maybe")
    assert {:error, %{code: :invalid_input}} = Flow.next(phases(), "Draft", :done, "yes")
    assert {:error, %{code: :invalid_input}} = Flow.next(phases(), "Review", :rejected, "yes")
  end
end
