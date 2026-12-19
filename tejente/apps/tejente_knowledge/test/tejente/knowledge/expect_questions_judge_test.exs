defmodule Tejente.Knowledge.ExpectQuestionsJudgeTest do
  @moduledoc "GP7–GP10: `expect_questions` skips a question as answered only when a judge says a claim does."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Gaps.Application.ExpectQuestions
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap, ScriptedJudge}

  @q "Which carpentry supplier do we use in Benimaclet?"

  defp world(opts \\ []), do: Tejente.Knowledge.Test.Fixture.setup(opts)
  defp gaps(w), do: w.d.scope |> Env.db() |> Map.fetch!(:gaps) |> OMap.values()

  defp expect(w, questions),
    do:
      ExpectQuestions.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        questions: questions
      })

  defp skipped(r, reason), do: Enum.find(r.skipped, &(&1.reason == reason))

  describe "GP7 only a claim the judge accepts answers" do
    test "GP7 a claim on the same topic that the judge rejects does not answer: the gap is born" do
      w = world()
      active_claim(w, area: "projects", text: @q)
      ScriptedJudge.respond(w.env, fn _q, _claim -> ScriptedJudge.verdict(false, 0.1) end)

      assert {:ok, r} = expect(w, [@q])
      assert [%{question: @q}] = r.created
      assert r.skipped == []
      assert [%{origin: :declared}] = gaps(w)
    end

    test "GP7 a claim the judge accepts answers, with its claim_id" do
      w = world()
      id = active_claim(w, area: "projects", text: @q)
      ScriptedJudge.respond(w.env, fn _q, _claim -> ScriptedJudge.verdict(true, 0.95) end)

      assert {:ok, r} = expect(w, [@q])
      assert r.created == []
      assert %{claim_id: ^id} = skipped(r, :answered)
      assert gaps(w) == []
    end

    test "GP7 a claim that is not active (still queued) is never judged" do
      w = world()

      {:ok, %{status: :queued}} =
        Tejente.Knowledge.Claims.Application.Propose.run(
          w.d,
          "pedro",
          cmd(area: "regulations", text: @q)
        )

      ScriptedJudge.respond(w.env, fn _q, _claim -> ScriptedJudge.verdict(true, 0.95) end)

      assert {:ok, %{created: [_], skipped: []}} = expect(w, [@q])
      assert ScriptedJudge.calls(w.env) == []
    end

    test "GP7 a verdict below the judge threshold is not an answer even if it says yes" do
      w = world()
      active_claim(w, area: "projects", text: @q)
      ScriptedJudge.respond(w.env, fn _q, _claim -> ScriptedJudge.verdict(true, 0.79) end)
      assert {:ok, %{created: [_], skipped: []}} = expect(w, [@q])
    end
  end

  describe "GP8 the answered skip shows why" do
    test "GP8 it carries the score, the confidence, the model and the threshold of the verdict" do
      w = world()
      id = active_claim(w, area: "projects", text: @q)

      ScriptedJudge.respond(w.env, fn _q, _claim ->
        ScriptedJudge.verdict(true, 0.93, confidence: 0.91, model: "judge-x")
      end)

      assert {:ok, r} = expect(w, [@q])

      assert %{
               question: @q,
               claim_id: ^id,
               score: 0.93,
               confidence: 0.91,
               judged_by: "judge-x",
               threshold: 0.8
             } = skipped(r, :answered)
    end
  end

  describe "GP9 it fails closed" do
    test "GP9 a judge that errors, raises or answers something else never produces answered" do
      for handler <- [
            fn _q, _c -> {:error, :timeout} end,
            fn _q, _c -> raise "boom" end,
            fn _q, _c -> {:ok, :yes} end,
            fn _q, _c -> {:ok, %{answers?: "yes", score: "high"}} end,
            fn _q, _c -> :ok end
          ] do
        w = world()
        active_claim(w, area: "projects", text: @q)
        ScriptedJudge.respond(w.env, handler)

        assert {:ok, r} = expect(w, [@q])
        assert [%{question: @q}] = r.created
        assert skipped(r, :answered) == nil
      end
    end

    test "GP9 with the default judge (NoJudge) every question becomes a gap" do
      w = world()
      active_claim(w, area: "projects", text: @q)
      d = %{w.d | judge: Tejente.Knowledge.Shared.Infrastructure.NoJudge}

      assert {:ok, r} =
               ExpectQuestions.run(d, "marta", %{
                 request_id: req(),
                 area: "projects",
                 questions: [@q]
               })

      assert [%{question: @q}] = r.created
      assert skipped(r, :answered) == nil
    end

    test "GP9 with no judge at all in the deps nothing is answered" do
      w = world()
      active_claim(w, area: "projects", text: @q)
      d = %{w.d | judge: nil}

      assert {:ok, %{created: [_]}} =
               ExpectQuestions.run(d, "marta", %{
                 request_id: req(),
                 area: "projects",
                 questions: [@q]
               })
    end
  end

  describe "GP10 how many claims are judged" do
    test "GP10 at most 3 claims are judged per question, the closest first" do
      w = world(config: %{candidate_threshold: 0.3})

      for i <- 1..5,
          do: active_claim(w, area: "projects", text: "#{@q} Variant number #{i} of the notes.")

      active_claim(w, area: "projects", text: @q)
      ScriptedJudge.respond(w.env, fn _q, _claim -> ScriptedJudge.verdict(false, 0.1) end)

      assert {:ok, _} = expect(w, [@q])
      calls = ScriptedJudge.calls(w.env)
      assert length(calls) == 3
      assert Enum.all?(calls, &(&1.question == @q))
    end

    test "GP10 none below candidate_threshold is judged, and with no candidate nothing is judged" do
      w = world(config: %{candidate_threshold: 0.99})
      active_claim(w, area: "projects", text: "Roof waterproofing cures for two weeks in winter.")
      ScriptedJudge.respond(w.env, fn _q, _claim -> ScriptedJudge.verdict(true, 0.99) end)

      assert {:ok, %{created: [_], skipped: []}} = expect(w, [@q])
      assert ScriptedJudge.calls(w.env) == []
    end

    test "GP10 it stops at the first claim the judge accepts" do
      w = world(config: %{candidate_threshold: 0.3})
      active_claim(w, area: "projects", text: @q)
      active_claim(w, area: "projects", text: "#{@q} Second variant of the notes.")
      ScriptedJudge.respond(w.env, fn _q, _claim -> ScriptedJudge.verdict(true, 0.9) end)

      assert {:ok, r} = expect(w, [@q])
      assert skipped(r, :answered)
      assert length(ScriptedJudge.calls(w.env)) == 1
    end
  end

  describe "GP11 verdicts are kept per question, claim version and model" do
    defp judged_yes(w),
      do: ScriptedJudge.respond(w.env, fn _q, _c -> ScriptedJudge.verdict(true, 0.9) end)

    test "GP11 declaring the same question again does not call the judge" do
      w = world()
      active_claim(w, area: "projects", text: @q)
      judged_yes(w)

      assert {:ok, first} = expect(w, [@q])
      assert %{score: 0.9} = skipped(first, :answered)
      assert length(ScriptedJudge.calls(w.env)) == 1

      assert {:ok, second} = expect(w, [@q])
      assert %{score: 0.9, confidence: 0.9} = skipped(second, :answered)
      assert length(ScriptedJudge.calls(w.env)) == 1
    end

    test "GP11 a rejection is kept too: asking again does not pay again" do
      w = world()
      active_claim(w, area: "projects", text: @q)
      ScriptedJudge.respond(w.env, fn _q, _c -> ScriptedJudge.verdict(false, 0.2) end)

      assert {:ok, %{created: [_]}} = expect(w, [@q])
      assert {:ok, _} = expect(w, [@q])
      assert length(ScriptedJudge.calls(w.env)) == 1
    end

    test "GP11 another version of the claim is judged again" do
      w = world()
      id = active_claim(w, area: "projects", text: @q)
      judged_yes(w)
      assert {:ok, _} = expect(w, [@q])

      {:ok, _} =
        Tejente.Knowledge.Claims.Application.Propose.run(
          w.d,
          "marta",
          cmd(area: "projects", text: @q <> " Updated.", type: :change, about: id)
        )

      assert {:ok, _} = expect(w, [@q])
      assert length(ScriptedJudge.calls(w.env)) == 2
    end

    test "GP11 another model is judged again" do
      w = world()
      active_claim(w, area: "projects", text: @q)
      judged_yes(w)
      assert {:ok, _} = expect(w, [@q])

      d = %{w.d | config: Map.put(w.d.config, :judge_model, "other/model")}

      assert {:ok, _} =
               ExpectQuestions.run(d, "marta", %{
                 request_id: req(),
                 area: "projects",
                 questions: [@q]
               })

      assert length(ScriptedJudge.calls(w.env)) == 2
    end

    test "GP11 an error is never kept" do
      w = world()
      active_claim(w, area: "projects", text: @q)
      ScriptedJudge.respond(w.env, fn _q, _c -> {:error, :timeout} end)
      assert {:ok, _} = expect(w, [@q])
      assert {:ok, _} = expect(w, [@q])
      assert length(ScriptedJudge.calls(w.env)) == 2
    end
  end

  describe "GP12 the judgement is attributed to the area" do
    test "GP12 the judge is called with the area of the declaration in the caller of the scope" do
      w = world()
      active_claim(w, area: "projects", text: @q)
      judged_yes(w)
      assert {:ok, _} = expect(w, [@q])
      assert [%{area: "projects"}] = ScriptedJudge.calls(w.env)
    end
  end
end
