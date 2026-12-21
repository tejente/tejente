defmodule Tejente.Knowledge.Test.Contracts.AnswerVerdictsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "AnswerVerdicts" do
        test "CT6 keeps one verdict per question, claim, version and model, replacing on save" do
          a = adapters()
          s = a.d.scope
          v = a.d.verdicts
          first = %{score: 0.25, confidence: 0.5}

          assert v.get(s, "h1", "claim_1", 1, "m") == nil
          :ok = v.save(s, "h1", "claim_1", 1, "m", first)
          # whole numbers come back as floats, and nothing else of the verdict is kept
          :ok = v.save(s, "h2", "claim_1", 1, "m", %{score: 1, confidence: 0, cached?: true})

          assert v.get(s, "h1", "claim_1", 1, "m") == first
          assert v.get(s, "h2", "claim_1", 1, "m") === %{score: 1.0, confidence: 0.0}

          for key <- [
                ["h3", "claim_1", 1, "m"],
                ["h1", "claim_2", 1, "m"],
                ["h1", "claim_1", 2, "m"],
                ["h1", "claim_1", 1, "n"]
              ],
              do: assert(apply(v, :get, [s | key]) == nil)

          :ok = v.save(s, "h1", "claim_1", 1, "m", %{score: 0.75, confidence: 1.0})
          assert v.get(s, "h1", "claim_1", 1, "m") == %{score: 0.75, confidence: 1.0}
        end

        test "CT6 keeps the verdicts of each network apart" do
          a = adapters()
          s = a.d.scope
          other = other_scope(a)
          v = a.d.verdicts

          :ok = v.save(s, "h1", "claim_1", 1, "m", %{score: 0.25, confidence: 0.5})
          assert v.get(other, "h1", "claim_1", 1, "m") == nil
          :ok = v.save(other, "h1", "claim_1", 1, "m", %{score: 0.75, confidence: 0.5})
          assert v.get(s, "h1", "claim_1", 1, "m").score == 0.25
          assert v.get(other, "h1", "claim_1", 1, "m").score == 0.75
        end
      end
    end
  end
end
