defmodule Tejente.Knowledge.ExpectQuestionsBatteryTest do
  @moduledoc """
  GP7 regression battery: the 15 real cases where `expect_questions` skipped a question as `answered`
  because a claim only talked about its topic (2 of `coordinacion`, 2026-12-15; 13 of `contexto`,
  2026-12-16), rebuilt as fixtures, plus controls that do have a specific claim. The judge is an
  in-memory one that says yes only when the claim states the facts of the question: CI never calls
  the real endpoint. The real model is measured by hand in a throwaway network.
  """
  use ExUnit.Case, async: true

  @external_resource Path.join(__DIR__, "../../fixtures/expect_questions_battery.json")

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Gaps.Application.ExpectQuestions
  alias Tejente.Knowledge.Test.InMemory.ScriptedJudge

  @fixture __DIR__
           |> Path.join("../../fixtures/expect_questions_battery.json")
           |> File.read!()
           |> JSON.decode!()

  @cases @fixture["cases"]
  @controls @fixture["controls"]

  # the facts a claim must state, by question
  @terms Map.new(@cases ++ @controls, &{&1["question"], &1["answer_terms"]})

  defp world do
    # a low candidate threshold: the generic claims must reach the judge, or the battery proves nothing
    w = Tejente.Knowledge.Test.Fixture.setup(config: %{candidate_threshold: 0.1})

    ScriptedJudge.respond(w.env, fn question, claim ->
      text = String.downcase(claim.text)
      yes? = Enum.all?(Map.fetch!(@terms, question), &String.contains?(text, &1))
      ScriptedJudge.verdict(yes?, if(yes?, do: 0.95, else: 0.05))
    end)

    w
  end

  defp expect(w, questions),
    do:
      ExpectQuestions.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        questions: questions
      })

  test "the battery has the 15 real cases" do
    assert length(@cases) == 15
    assert Enum.count(@cases, &(&1["area"] == "coordinacion")) == 2
    assert Enum.count(@cases, &(&1["area"] == "contexto")) == 13
  end

  for c <- @cases do
    test "GP7 #{c["id"]}: a generic claim does not answer #{inspect(c["question"])}" do
      c = unquote(Macro.escape(c))
      w = world()
      active_claim(w, area: "projects", text: c["generic_claim"])

      assert {:ok, r} = expect(w, [c["question"]])
      assert [%{question: question}] = r.created
      assert question == c["question"]
      refute Enum.any?(r.skipped, &(&1.reason == :answered))

      # the generic claim did reach the judge: it was rejected, not unseen
      assert [%{question: ^question}] = ScriptedJudge.calls(w.env)
    end
  end

  for c <- @controls do
    test "GP7 control #{c["id"]}: a claim with the facts still answers #{inspect(c["question"])}" do
      c = unquote(Macro.escape(c))
      w = world()
      id = active_claim(w, area: "projects", text: c["claim"])

      assert {:ok, r} = expect(w, [c["question"]])
      assert r.created == []
      assert [%{reason: :answered, claim_id: ^id, score: 0.95}] = r.skipped
    end
  end
end
