defmodule Tejente.Knowledge.ReportGapTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Test.InMemory.OMap

  @q "Which aluminium joinery supplier do we use in Castellón?"
  @q_reworded "What aluminium joinery supplier do we use in Castellón?"
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @thickness "¿Qué espesor de lana mineral usamos en fachadas de zona climática B?"
  @conductivity "¿Qué conductividad térmica debe tener la lana mineral de las fachadas de zona climática B?"

  defp report(%{d: d}, actor, cmd) do
    {:ok, r} = ReportGap.run(d, actor, Map.put_new(cmd, :request_id, req()))
    r
  end

  # Real embedding models score both ADR-029 questions above the threshold; the test
  # embedder needs a lower one.
  defp similar_enough, do: Tejente.Knowledge.Test.Fixture.setup(config: [gap_similarity: 0.5])

  defp refute_joins(question) do
    w = similar_enough()
    report(w, "pedro", %{question: @thickness})
    assert report(w, "pedro", %{question: question}).is_new
  end

  defp gap_of(w, id), do: OMap.get(db(w).gaps, id)

  defp predicted(w, question) do
    [vector] = Context.embed!(w.d, [question], :query)

    :ok =
      w.d.gaps.save(tx(w.d), %Gap{
        id: "gap_p1",
        question: question,
        vector: vector,
        vector_model: "hashing-64",
        kind: :predicted,
        state: :predicted,
        requesters: [],
        count: 0
      })

    :ok = w.d.vectors.upsert(tx(w.d), "gap_p1", vector, %{kind: :gap, model: "hashing-64"})
  end

  describe "report_gap" do
    test "GA1 registers a new gap in the suggested area without notifying the owner" do
      w = setup()
      r = report(w, "pedro", %{question: "  #{@q}  ", suggested_area: "building-solutions"})

      assert %{
               is_new: true,
               promoted: false,
               count: 1,
               area: "building-solutions",
               assigned_to: "role:site-manager"
             } = r

      assert %{question: @q, state: :open, kind: :real, requesters: ["pedro"]} =
               gap_of(w, r.gap_id)

      assert %{kind: :gap, model: "hashing-64"} = OMap.get(db(w).vectors, r.gap_id).meta
      assert event_types(w) == ["GapRegistered"]
      assert db(w).outbox == []
    end

    test "GA2 a similar question joins the gap; count is distinct people" do
      w = setup()
      first = report(w, "pedro", %{question: @q, suggested_area: "building-solutions"})
      second = report(w, "marta", %{question: @q_reworded})
      third = report(w, "pedro", %{question: @q})

      assert %{is_new: false, count: 2, area: "building-solutions"} = second
      assert second.gap_id == first.gap_id
      assert third.count == 2
      assert OMap.size(db(w).gaps) == 1
      assert event_types(w) == ["GapRegistered", "GapRepeated", "GapRepeated"]
    end

    test "GA3 promotes a predicted gap when someone actually asks" do
      w = setup()
      predicted(w, @q)

      r = report(w, "pedro", %{question: @q_reworded, suggested_area: "building-solutions"})

      assert %{
               gap_id: "gap_p1",
               promoted: true,
               is_new: false,
               count: 1,
               area: "building-solutions"
             } = r

      assert %{kind: :real, state: :open} = gap_of(w, "gap_p1")
    end

    test "GA4 infers the area from the most similar claim, or leaves the gap unassigned" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)

      near =
        report(w, "pedro", %{question: "Ventilated facade insulation thickness in zone C?"})

      far = report(w, "pedro", %{question: "Who approves holiday requests?"})

      assert %{area: "building-solutions", assigned_to: "role:site-manager"} = near
      assert far[:area] == nil
      assert far[:assigned_to] == nil
      assert ReportGap.unassigned() == "_unassigned"
    end

    test "GA2 does not join resolved or closed gaps" do
      w = setup()
      first = report(w, "pedro", %{question: @q, suggested_area: "building-solutions"})

      :ok =
        w.d.gaps.save(tx(w.d), %{
          gap_of(w, first.gap_id)
          | state: :closed,
            close_reason: :not_covered
        })

      again = report(w, "marta", %{question: @q})
      assert again.is_new
      assert again.gap_id != first.gap_id
    end

    test "GA5 validates input and is idempotent" do
      w = setup()

      assert {:error, %{code: :question_required}} =
               ReportGap.run(w.d, "pedro", %{request_id: req(), question: " "})

      assert {:error, %{code: :area_not_found}} =
               ReportGap.run(w.d, "pedro", %{
                 request_id: req(),
                 question: @q,
                 suggested_area: "nope"
               })

      c = %{request_id: req(), question: @q}
      assert report(w, "pedro", c) == report(w, "pedro", c)
      assert OMap.size(db(w).gaps) == 1
    end

    test "SE6 gaps never appear in search results" do
      w = setup()
      report(w, "pedro", %{question: @q, suggested_area: "building-solutions"})
      assert {:ok, %{results: []}} = Search.run(w.d, "pedro", %{question: @q})
    end

    test "DE4 full loop: gap → proposal → approval notifies everyone who asked" do
      w = setup()
      gap = report(w, "pedro", %{question: @q, suggested_area: "building-solutions"})
      report(w, "marta", %{question: @q_reworded})

      {:ok, p} =
        Propose.run(
          w.d,
          "pedro",
          cmd(
            area: "building-solutions",
            text: "In Castellón we use Aluminios Levante.",
            resolves_gap: gap.gap_id
          )
        )

      {:ok, _} =
        Decide.run(w.d, "ana", %{request_id: req(), ids: [p.claim_id], action: :approve})

      assert gap_of(w, gap.gap_id).state == :resolved
      assert delivered(w, "pedro") != []
      assert delivered(w, "marta") != []
    end
  end

  describe "report_gap: a different question on the same subject (ADR-029)" do
    test "GA2 opens its own gap and leaves the predicted one alone" do
      w = similar_enough()
      predicted(w, @thickness)

      r = report(w, "pedro", %{question: @conductivity, suggested_area: "building-solutions"})

      assert %{is_new: true, promoted: false} = r
      assert r.gap_id != "gap_p1"
      assert %{question: @conductivity, state: :open} = gap_of(w, r.gap_id)
      assert %{question: @thickness, state: :predicted} = gap_of(w, "gap_p1")
    end

    test "GA2 still finds the same question behind a closer, different one" do
      w = similar_enough()
      first = report(w, "pedro", %{question: @thickness})
      report(w, "pedro", %{question: @conductivity})

      again =
        report(w, "marta", %{
          question: "Espesor de la lana mineral en las fachadas de la zona climática B"
        })

      assert %{is_new: false, count: 2} = again
      assert again.gap_id == first.gap_id
    end

    test "GA2 does not join another zone letter" do
      refute_joins("¿Qué espesor de lana mineral usamos en fachadas de zona climática C?")
    end

    test "GA2 does not join another material" do
      refute_joins("¿Qué espesor de lana de roca usamos en fachadas de zona climática B?")
    end

    test "GA2 does not join a negation" do
      refute_joins("¿Qué espesor de lana mineral no usamos en fachadas de zona climática B?")
    end
  end
end
