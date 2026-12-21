defmodule Tejente.Knowledge.Test.Contracts.UsageLogContract do
  @moduledoc false

  # `activity`; `record`, `list` and `answer_counts` are in `OtherStoresContract`. The port is written outside
  # transactions, so there is no rollback to check.
  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "UsageLog activity" do
        test "CT6 gives the newest entries first since a date, by actor and how they were made" do
          a = adapters()
          s = a.d.scope

          for entry <- [
                usage(question: "q3", at: day(10), vector: [1, 0], candidates: ["claim_1"]),
                usage(question: "q10", at: day(11), actor: "marta", human: true),
                usage(question: "q2", at: day(12)),
                usage(question: "q1", at: day(11), human: false),
                usage(question: "q0", at: day(9))
              ],
              do: :ok = a.d.usage.record(s, entry)

          activity = fn filter ->
            a.d.usage.activity(s, Map.merge(%{from: day(10), limit: 10}, filter))
          end

          questions = &Enum.map(activity.(&1), fn row -> row.entry.question end)

          # the order is the one they were recorded in, not that of their dates
          assert questions.(%{}) == ~w(q1 q2 q10 q3)
          assert questions.(%{limit: 2}) == ~w(q1 q2)
          assert questions.(%{actor: "marta"}) == ~w(q10)
          assert questions.(%{actor: nil}) == ~w(q1 q2 q10 q3)
          assert questions.(%{agent_made: true}) == ~w(q2 q3)
          assert questions.(%{agent_made: false}) == ~w(q1 q2 q10 q3)
          assert questions.(%{from: day(12)}) == ~w(q2)

          rows = activity.(%{})
          positions = Enum.map(rows, & &1.seq)
          assert positions == positions |> Enum.uniq() |> Enum.sort(:desc)

          # without the vector and the candidates, with everything else
          assert List.last(rows).entry == usage(question: "q3", at: day(10))
        end

        test "CT6 keeps the usage of each network apart" do
          a = adapters()
          s = a.d.scope
          other = other_scope(a)
          all = %{from: day(1), limit: 10}

          :ok = a.d.usage.record(s, usage(question: "ours"))
          assert a.d.usage.activity(other, all) == []
          assert a.d.usage.list(other, %{}) == []
          assert a.d.usage.answer_counts(other, day(1)) == %{}

          :ok = a.d.usage.record(other, usage(question: "theirs"))
          assert [%{entry: %{question: "ours"}}] = a.d.usage.activity(s, all)
        end
      end
    end
  end
end
