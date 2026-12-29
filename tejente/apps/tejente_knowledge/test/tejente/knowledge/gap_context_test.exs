defmodule Tejente.Knowledge.GapContextTest do
  # SPRINT-147: who may know the answer of a gap, and what whoever decides it reads of it.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Search.Application.Explore

  @q "Which aluminium joinery supplier do we use in Castellón?"

  defp report(w, actor, fields) do
    cmd =
      Map.merge(%{request_id: req(), question: @q, suggested_area: "building-solutions"}, fields)

    ReportGap.run(w.d, actor, cmd)
  end

  defp report!(w, actor, fields) do
    {:ok, r} = report(w, actor, fields)
    r
  end

  defp review(w, actor) do
    {:ok, %{review: review}} = Explore.run(w.d, actor, %{mode: :to_review})
    review
  end

  defp gap_events(w),
    do: for(e <- db(w).events, String.starts_with?(e.stream, "gap:"), do: e)

  defp append(w, gap_id, data) do
    :ok =
      w.d.events.append(tx(w.d), [
        %{
          id: "event_old_#{System.unique_integer([:positive])}",
          type: "GapRepeated",
          at: ~U[2026-12-01 10:00:00Z],
          actor: "pedro",
          area: "building-solutions",
          stream: "gap:" <> gap_id,
          data: data
        }
      ])
  end

  test "GA10 mayKnow goes in the event of the gap, and nobody is told" do
    w = setup()
    r = report!(w, "pedro", %{may_know: ["ana", "marta", "ana"], context: "for a quote"})

    assert [%{data: %{may_know: ["ana", "marta"], context: "for a quote"}}] = gap_events(w)
    assert db(w).outbox == []
    refute Map.has_key?(w.d.gaps.get(w.d.scope, r.gap_id) |> Map.from_struct(), :may_know)

    report!(w, "eva", %{may_know: []})
    refute Map.has_key?(List.last(gap_events(w)).data, :may_know)
  end

  test "GA10 mayKnow refuses who is not a member and a fourth person, all alike" do
    w = setup()

    for bad <- [["nobody"], ["ana", "someone_of_another_network"], [7], "ana", ["a\u0000"]] do
      assert {:error, %{code: code}} = report(w, "pedro", %{may_know: bad})
      assert code in [:unknown_member, :invalid_input], inspect(bad)
    end

    {:error, unknown} = report(w, "pedro", %{may_know: ["nobody"]})
    {:error, other} = report(w, "pedro", %{may_know: ["nobody_else"]})

    assert String.replace(unknown.message, "nobody", "x") ==
             String.replace(other.message, "nobody_else", "x")

    assert {:error, %{code: :invalid_input}} =
             report(w, "pedro", %{may_know: ~w(ana marta luis rosa)})

    assert gap_events(w) == []
    assert {:ok, _} = report(w, "pedro", %{may_know: ~w(ana marta luis)})
  end

  test "GA10 two people that report the same gap with different names keep both, and GA11 the owner reads them" do
    w = setup()
    first = report!(w, "pedro", %{may_know: ["marta"], context: "to quote a facade"})
    second = report!(w, "eva", %{may_know: ["rosa"], context: "for the audit"})
    assert first.gap_id == second.gap_id

    assert %{gaps: [gap]} = review(w, "ana")
    assert Enum.sort(gap.may_know) == ["marta", "rosa"]
    assert gap.contexts == ["for the audit", "to quote a facade"]
    refute Map.has_key?(gap, :contexts_left_out)
    # who asked is said nowhere
    text = inspect(gap, limit: :infinity)
    refute text =~ "pedro"
    refute text =~ "eva"
  end

  test "GA11 who only reads the area does not read them" do
    w = setup()
    report!(w, "pedro", %{may_know: ["marta"], context: "to quote a facade"})

    for actor <- ~w(pedro marta rosa eva) do
      text = inspect(review(w, actor), limit: :infinity)
      refute text =~ "to quote a facade", actor
      refute text =~ "may_know", actor
    end
  end

  test "GA11 gives the last 5 contexts, also those written before, and none with data the area does not keep" do
    w = setup()
    r = report!(w, "pedro", %{})
    # written before this: no context, a blank one, one with an e-mail, and data that was purged
    append(w, r.gap_id, %{question: @q, count: 1})
    append(w, r.gap_id, %{context: "   "})
    append(w, r.gap_id, %{context: "old, ask someone@example.com"})
    append(w, r.gap_id, %{})
    append(w, r.gap_id, %{may_know: ["gone_member", "rosa"]})

    for n <- 1..6, do: report!(w, "pedro", %{context: "reason #{n}"})
    report!(w, "eva", %{context: "call 600123123 or write to boss@example.com"})

    assert %{gaps: [gap]} = review(w, "ana")
    assert gap.contexts == Enum.map(6..2//-1, &"reason #{&1}")
    assert gap.may_know == ["rosa"]
    assert gap.contexts_left_out =~ "1 context"

    # a page with no contexts says nothing of them
    w = setup()
    report!(w, "pedro", %{})
    assert %{gaps: [gap]} = review(w, "ana")
    refute Map.has_key?(gap, :contexts)
    refute Map.has_key?(gap, :may_know)
  end

  test "GA11 a predicted gap has them too once somebody reports it" do
    w = setup()
    report!(w, "pedro", %{context: "why"})

    assert %{gaps: [%{contexts: ["why"]}], predicted: []} = review(w, "ana")
  end
end
