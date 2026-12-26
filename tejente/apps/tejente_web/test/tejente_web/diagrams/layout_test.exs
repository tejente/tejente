defmodule TejenteWeb.Diagrams.LayoutTest do
  use ExUnit.Case, async: true

  alias TejenteWeb.Diagrams.Layout
  alias TejenteWeb.Test.DiagramFixtures, as: F

  test "DG3 a linear workflow is only the thread, down to the end" do
    edges = Layout.edges(F.linear().phases)
    assert Enum.map(edges.thread, &{&1.from, &1.answers}) == [{0, []}, {1, []}, {2, []}]
    assert edges.side == []
    assert edges.handoffs == []
  end

  test "DG3 yes/no are two branches; jumps and returns go through a side lane" do
    edges = Layout.edges(F.branched().phases)

    # Review: no goes to the next phase along the thread, yes jumps over it
    assert %{from: 1, answers: ["no"]} = Enum.find(edges.thread, &(&1.from == 1))

    assert Enum.sort_by(edges.side, & &1.from) == [
             %{from: 1, to: 3, kind: :advance, answers: ["yes"]},
             %{from: 2, to: 1, kind: :blocked, answers: []}
           ]

    assert edges.handoffs == [%{from: 3, to: %{person: "marta"}}]
  end

  test "DG3 both answers to the same phase are one line" do
    phases = [
      %{name: "A", branches: [%{answer: "yes", to: "B"}, %{answer: "no", to: "B"}]},
      %{name: "B"}
    ]

    assert [%{from: 0, answers: ["yes", "no"]}, %{from: 1}] = Layout.edges(phases).thread
  end

  test "DG3 overlapping side lines never share a lane" do
    edges = Layout.edges(F.long().phases)
    assert Enum.any?(edges.side, &(&1.to < &1.from))

    spans = Enum.map(edges.side, &{min(&1.from, &1.to) * 100, max(&1.from, &1.to) * 100})
    lanes = Layout.lanes(spans)
    assert length(lanes) == length(spans)

    for {{a, la}, i} <- Enum.with_index(Enum.zip(spans, lanes)),
        {{b, lb}, j} <- Enum.with_index(Enum.zip(spans, lanes)),
        i < j,
        la == lb do
      assert elem(a, 1) < elem(b, 0) or elem(b, 1) < elem(a, 0)
    end
  end
end
