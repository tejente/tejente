defmodule Tejente.Knowledge.ExploreTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims}
  alias Tejente.Knowledge.Gaps.Application.{ReportGap, UpdateGap}
  alias Tejente.Knowledge.Search.Application.{Explore, Search}
  alias Tejente.Knowledge.Subscriptions.Application.ListAreas
  alias Tejente.Knowledge.Test.InMemory.{Clock, HashingEmbedder, OMap, ScriptedLlm, UsageLog}

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @epdm "Flat roof waterproofing uses EPDM membranes."
  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @question "mineral wool insulation thickness in ventilated facade zone B?"
  @other "mineral wool insulation conductivity in ventilated facade zone B?"

  # A model that turns "id: text" lines into "What about <text>?" (or what `override` says).
  defp good_model(w, override \\ %{}) do
    ScriptedLlm.respond(w.env, fn req ->
      %{
        "questions" =>
          req.prompt
          |> String.split("\n")
          |> Enum.map(fn line ->
            [id | rest] = String.split(line, ": ")
            text = rest |> Enum.join(": ") |> String.replace(~r/\.$/, "")
            %{"id" => id, "question" => Map.get(override, id, "What about #{text}?")}
          end)
      }
    end)
  end

  defp explore(w, actor, cmd) do
    {:ok, r} = Explore.run(w.d, actor, cmd)
    r
  end

  defp search(w, actor, cmd), do: {:ok, _} = Search.run(w.d, actor, cmd)

  defp report(w, actor, cmd) do
    {:ok, r} = ReportGap.run(w.d, actor, Map.put(cmd, :request_id, req()))
    r
  end

  defp llm_calls(w), do: ScriptedLlm.calls(w.env)

  # Real embedding models score these questions above the thresholds; the test
  # embedder needs lower ones.
  defp low_thresholds,
    do: Tejente.Knowledge.Test.Fixture.setup(config: [answer_threshold: 0.5, gap_similarity: 0.5])

  describe "explore: answerable (ADR-014)" do
    test "EX1 suggests questions the network answers, and caches them per claim version" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)
      active_claim(w, area: "building-solutions", text: @epdm)
      good_model(w)

      r = explore(w, "pedro", %{mode: :answerable, areas: ["building-solutions"]})
      refute r.degraded
      assert length(r.items) == 2

      assert %{answerable: true, question: question} =
               Enum.find(r.items, &(&1[:claim_id] == wool))

      assert question =~ "mineral wool"
      assert length(llm_calls(w)) == 1

      explore(w, "pedro", %{mode: :answerable, areas: ["building-solutions"]})
      # served from the cache
      assert length(llm_calls(w)) == 1
      # the round trip does not count as usage
      assert UsageLog.entries(w.d.scope) == []
    end

    test "EX1 drops a question that fails the round trip" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)

      for n <- 1..4,
          do:
            active_claim(w,
              area: "building-solutions",
              text: "Flat roof #{n} waterproofing uses EPDM membranes."
            )

      good_model(w, %{wool => "Which EPDM membrane waterproofing do flat roofs use?"})

      r = explore(w, "pedro", %{mode: :answerable, limit: 10})
      refute wool in Enum.map(r.items, & &1[:claim_id])
      assert length(r.items) == 4
    end

    test "EX2 ignores invented ids and degrades when the model fails" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)

      ScriptedLlm.respond(w.env, fn _ ->
        %{"questions" => [%{"id" => "claim_999", "question" => "Invented?"}]}
      end)

      assert explore(w, "pedro", %{mode: :answerable}) == %{items: [], degraded: true}
      # one retry
      assert length(llm_calls(w)) == 2

      ScriptedLlm.respond(w.env, fn _ -> raise "timeout" end)
      assert explore(w, "pedro", %{mode: :answerable}).degraded
    end
  end

  describe "explore: likely_gaps (ADR-014)" do
    test "EX3 turns repeated failed searches into one predicted gap, which report_gap promotes" do
      w = setup()
      q = "Which carpentry supplier do we use in Benimaclet?"
      for who <- ["pedro", "marta", "pedro"], do: search(w, who, %{question: q})

      r = explore(w, "ana", %{mode: :likely_gaps})
      first = hd(r.items)
      assert %{question: ^q, answerable: false, gap_kind: :predicted} = first
      assert first.reason =~ "3 search(es)"
      gap_id = first.gap_id
      # GP1/GP2: the gap was born from the first failed search, with who asked
      assert %{kind: :predicted, requesters: ["pedro", "marta"], count: 2} =
               OMap.get(db(w).gaps, gap_id)

      explore(w, "ana", %{mode: :likely_gaps})
      # not duplicated
      assert OMap.size(db(w).gaps) == 1

      assert %{gap_id: ^gap_id, promoted: true} = report(w, "pedro", %{question: q})
    end

    test "EX3 suggests checking expired claims" do
      w = setup()
      norm = active_claim(w, area: "regulations", text: @zone_b)
      Clock.advance_days(w.env, 200)
      {:ok, _} = ExpireClaims.run(w.d)

      r = explore(w, "luis", %{mode: :likely_gaps, areas: ["regulations"]})
      first = hd(r.items)
      expected = ~s(Is this still valid: "#{@zone_b}"?)
      assert %{claim_id: ^norm, question: ^expected} = first
      assert first.reason =~ "expired on"
    end

    test "EX3 a predicted gap takes the area of the closest claim its searches found" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)
      q = "Which scaffolding system do we use on the retrofit?"

      for who <- ["pedro", "marta"], do: search(w, who, %{question: q})

      [item] = explore(w, "ana", %{mode: :likely_gaps}).items
      assert item.area == "building-solutions"
      assert %{area: "building-solutions", kind: :predicted} = OMap.get(db(w).gaps, item.gap_id)
    end

    test "EX3 an area assigned by hand beats the one the searches suggest" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)
      q = "Which scaffolding system do we use on the retrofit?"

      for who <- ["pedro", "marta"], do: search(w, who, %{question: q})

      [item] = explore(w, "ana", %{mode: :likely_gaps}).items
      assert item.area == "building-solutions"

      {:ok, %{results: [%{ok: true}]}} =
        UpdateGap.run(w.d, "marta", %{ids: [item.gap_id], action: :assign, area: "projects"})

      [again] = explore(w, "ana", %{mode: :likely_gaps}).items
      assert %{gap_id: gap_id, area: "projects"} = again
      assert gap_id == item.gap_id
    end

    test "GA2 an owner dismisses a predicted gap with no area in one step" do
      w = setup()
      q = "Which carpet goes in the archive room?"

      for who <- ["pedro", "marta"], do: search(w, who, %{question: q})

      [item] = explore(w, "ana", %{mode: :likely_gaps}).items
      assert item[:area] == nil

      {:ok, %{results: [%{ok: true}]}} =
        Decide.run(w.d, "ana", %{
          request_id: req(),
          ids: [item.gap_id],
          action: :close_gap,
          close_reason: :duplicate
        })

      assert %{state: :closed, close_reason: :duplicate} = OMap.get(db(w).gaps, item.gap_id)
      assert explore(w, "ana", %{mode: :likely_gaps}).items == []
    end

    test "GA2 someone who decides nowhere cannot dismiss an unassigned prediction" do
      w = setup()
      q = "Which carpet goes in the archive room?"

      for who <- ["pedro", "marta"], do: search(w, who, %{question: q})

      [item] = explore(w, "ana", %{mode: :likely_gaps}).items

      assert {:ok, %{results: [%{ok: false, error: %{code: :gap_unassigned}}]}} =
               Decide.run(w.d, "pedro", %{
                 request_id: req(),
                 ids: [item.gap_id],
                 action: :close_gap,
                 close_reason: :duplicate
               })
    end
  end

  describe "explore: popular and for_me (ADR-014)" do
    test "EX4 popular: real gaps by requesters, then frequent questions" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)

      for who <- ["pedro", "marta"],
          do:
            search(w, who, %{
              question: "ventilated facade insulation mineral wool zone B",
              areas: ["building-solutions"]
            })

      for who <- ["pedro", "marta", "rosa"],
          do:
            report(w, who, %{
              question: "Delivery time of the window supplier?",
              suggested_area: "building-solutions"
            })

      r = explore(w, "ana", %{mode: :popular})

      assert Enum.map(r.items, &{&1.question, &1.reason}) == [
               {"Delivery time of the window supplier?", "asked by 3 people"},
               {"ventilated facade insulation mineral wool zone B",
                "asked 2 time(s) in the last 30 days"}
             ]

      assert Enum.at(r.items, 1).answerable
    end

    test "EX4 for_me: limited to the actor's areas and ranked by the context" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)
      active_claim(w, area: "building-solutions", text: @epdm)
      active_claim(w, area: "regulations", text: @zone_b)
      good_model(w)

      r = explore(w, "ana", %{mode: :for_me, context: "flat roof waterproofing"})
      assert Enum.all?(r.items, &(&1[:area] in ["building-solutions", nil]))
      assert hd(r.items).question =~ "EPDM"
      # for_me never writes predicted gaps
      assert OMap.size(db(w).gaps) == 0
    end

    test "EX4 validates input" do
      w = setup()

      assert {:error, %{code: :invalid_input}} =
               Explore.run(w.d, "pedro", %{mode: :popular, limit: 0})

      assert {:error, %{code: :not_found}} =
               Explore.run(w.d, "pedro", %{mode: :popular, areas: ["nowhere"]})
    end
  end

  describe "explore: questions answered since they were asked (ADR-029)" do
    test "EX3 likely_gaps drops a failed search once an active claim answers it" do
      w = low_thresholds()
      search(w, "pedro", %{question: @question})
      search(w, "marta", %{question: @question})

      assert Enum.map(explore(w, "ana", %{mode: :likely_gaps}).items, & &1.question) == [
               @question
             ]

      active_claim(w, area: "building-solutions", text: @wool)

      assert explore(w, "ana", %{mode: :likely_gaps}).items == []
      assert explore(w, "ana", %{mode: :to_review}).review.gaps == []
    end

    test "EX5 to_review keeps a gap someone asked, and points at the claim that may answer it" do
      w = low_thresholds()

      gap =
        report(w, "pedro", %{question: @question, suggested_area: "building-solutions"})

      [first] = explore(w, "ana", %{mode: :to_review}).review.gaps
      assert first[:possible_answer] == nil

      wool = active_claim(w, area: "building-solutions", text: @wool)

      %{review: review} = explore(w, "ana", %{mode: :to_review})
      gap_id = gap.gap_id

      assert [%{id: ^gap_id, possible_answer: %{claim_id: ^wool, text: @wool}}] = review.gaps
    end

    test "EX3 likely_gaps keeps different questions on one subject apart" do
      w = low_thresholds()

      for who <- ["pedro", "marta"] do
        search(w, who, %{question: @question})
        search(w, who, %{question: @other})
      end

      r = explore(w, "ana", %{mode: :likely_gaps})

      assert Enum.sort(Enum.map(r.items, & &1.question)) == Enum.sort([@other, @question])
      assert OMap.size(db(w).gaps) == 2
    end

    test "EX3 one vague search with candidates is a weak question, not a gap" do
      w =
        Tejente.Knowledge.Test.Fixture.setup(
          config: [answer_threshold: 0.9, weak_threshold: 0.05, gap_similarity: 0.5]
        )

      active_claim(w, area: "building-solutions", text: @wool)

      search(w, "pedro", %{question: @question})

      r = explore(w, "ana", %{mode: :likely_gaps})
      assert r.items == []
      assert [%{weak: true, answerable: false}] = r.weak_questions
      assert OMap.size(db(w).gaps) == 0
    end

    test "EX3 mode :weak returns the weak questions and writes nothing" do
      w =
        Tejente.Knowledge.Test.Fixture.setup(
          config: [answer_threshold: 0.9, weak_threshold: 0.05, gap_similarity: 0.5]
        )

      wool = active_claim(w, area: "building-solutions", text: @wool)
      search(w, "pedro", %{question: @question})

      r = explore(w, "ana", %{mode: :weak})

      assert [%{weak: true, answerable: false, claim_id: ^wool}] = r.items
      assert OMap.size(db(w).gaps) == 0
    end

    test "EX3 a question closed as duplicate is not predicted again" do
      w = low_thresholds()
      q = "Which carpentry supplier do we use in Benimaclet?"

      canon = report(w, "pedro", %{question: q, suggested_area: "building-solutions"})

      :ok =
        w.d.gaps.save(tx(w.d), %{
          OMap.get(db(w).gaps, canon.gap_id)
          | state: :closed,
            close_reason: :not_covered
        })

      for who <- ["pedro", "marta"],
          do: search(w, who, %{question: q, areas: ["building-solutions"]})

      [item] = explore(w, "ana", %{mode: :likely_gaps}).items

      {:ok, %{results: [%{ok: true}]}} =
        Decide.run(w.d, "ana", %{
          request_id: req(),
          ids: [item.gap_id],
          action: :close_gap,
          close_reason: :duplicate,
          reason: "same question"
        })

      assert OMap.get(db(w).gaps, item.gap_id).canonical_gap_id == canon.gap_id
      assert explore(w, "ana", %{mode: :likely_gaps}).items == []
    end

    test "GA2 closing as duplicate without a canonical gap suppresses the question" do
      w = low_thresholds()
      q = "Which supplier signs the completion certificate?"

      for who <- ["pedro", "marta"],
          do: search(w, who, %{question: q, areas: ["building-solutions"]})

      [item] = explore(w, "ana", %{mode: :likely_gaps}).items

      {:ok, %{results: [%{ok: true}]}} =
        Decide.run(w.d, "ana", %{
          request_id: req(),
          ids: [item.gap_id],
          action: :close_gap,
          close_reason: :duplicate,
          reason: "answered elsewhere"
        })

      assert %{canonical_gap_id: nil, state: :closed} = OMap.get(db(w).gaps, item.gap_id)
      assert explore(w, "ana", %{mode: :likely_gaps}).items == []

      again = report(w, "luis", %{question: q, suggested_area: "building-solutions"})
      assert again.gap_id == item.gap_id
      assert again.reopened
      assert OMap.get(db(w).gaps, item.gap_id).state == :open
    end

    test "GA2 report_gap reopens the canonical gap of a closed duplicate" do
      w = low_thresholds()
      q = "Which carpentry supplier do we use in Benimaclet?"

      canon = report(w, "pedro", %{question: q, suggested_area: "building-solutions"})

      :ok =
        w.d.gaps.save(tx(w.d), %{
          OMap.get(db(w).gaps, canon.gap_id)
          | state: :closed,
            close_reason: :not_covered
        })

      dup = report(w, "marta", %{question: q, suggested_area: "building-solutions"})
      assert dup.gap_id != canon.gap_id

      {:ok, %{results: [%{ok: true}]}} =
        Decide.run(w.d, "ana", %{
          request_id: req(),
          ids: [dup.gap_id],
          action: :close_gap,
          close_reason: :duplicate,
          reason: "same question"
        })

      again = report(w, "luis", %{question: q})
      assert again.gap_id == canon.gap_id
      assert again.reopened
      assert OMap.get(db(w).gaps, canon.gap_id).state == :open
    end
  end

  describe "predicted gaps with an owner (ADR-038)" do
    test "EX6 a prediction left without an area takes the one its searches suggest" do
      w = setup()
      q = "Which scaffolding system do we use on the retrofit?"

      # No claim yet: the prediction is created without an area.
      for who <- ["pedro", "marta"], do: search(w, who, %{question: q})
      [item] = explore(w, "ana", %{mode: :likely_gaps}).items
      assert item[:area] == nil

      # A claim appears in an area and a later search of the same question returns it.
      active_claim(w, area: "building-solutions", text: @wool)
      Clock.set(w.env, DateTime.add(w.d.clock.now(w.d.scope), 60, :second))
      search(w, "pedro", %{question: q})

      [again] = explore(w, "ana", %{mode: :likely_gaps}).items
      assert again.area == "building-solutions"
      assert OMap.get(db(w).gaps, again.gap_id).area == "building-solutions"

      {:ok, areas} = ListAreas.run(w.d, "ana", %{})
      assert Enum.find(areas, &(&1.id == "building-solutions")).counts.predicted_gaps == 1
    end
  end

  describe "weak questions (ADR-036, WB19)" do
    test "EX7 a weak question a claim answers now is not offered again" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)

      # The same vector as the claim: the network answers it now, with these words or others.
      weakened(w, "para qué sirve la lana", HashingEmbedder.vector(@wool))
      assert explore(w, "ana", %{mode: :weak}).items == []

      weakened(w, "cuántos tornillos lleva el anclaje", List.duplicate(-0.05, 64))

      assert Enum.map(explore(w, "ana", %{mode: :weak}).items, & &1.question) == [
               "cuántos tornillos lleva el anclaje"
             ]
    end

    defp weakened(w, question, vector) do
      :ok =
        w.d.usage.record(w.d.scope, %{
          at: w.d.clock.now(w.d.scope),
          actor: "pedro",
          question: question,
          areas: nil,
          answered: false,
          outcome: :weak,
          result_ids: [],
          vector: vector,
          vector_model: w.d.embedder.model(w.d.scope),
          candidates: []
        })
    end
  end
end
