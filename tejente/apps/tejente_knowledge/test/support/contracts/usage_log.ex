defmodule Tejente.Knowledge.Test.Contracts.UsageLogContract do
  @moduledoc false

  # `activity` and `answerers`; `record`, `list` and `answer_counts` are in `OtherStoresContract`. The port is written outside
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

        test "CT6 OG3 gives, for each claim that answered, up to two of who got it answered" do
          a = adapters()
          s = a.d.scope
          near = &%{id: &1, score: &2}

          for entry <- [
                usage(actor: "ana", answered: true, result_ids: ~w(c1 c2), answered_by: ~w(c1)),
                usage(actor: "ana", answered: true, result_ids: ~w(c1), answered_by: ~w(c1)),
                usage(actor: "luis", answered: true, result_ids: ~w(c1), answered_by: ~w(c1)),
                usage(actor: "rosa", answered: true, result_ids: ~w(c1), answered_by: ~w(c1)),
                # recorded before `answered_by`: the closest claims of its results, near enough
                usage(
                  actor: "marta",
                  at: day(12),
                  answered: true,
                  result_ids: ~w(c3 c4),
                  candidates: [near.("c3", 0.9), near.("c4", 0.2), near.("c5", 0.9)]
                ),
                usage(actor: "eva", answered: false, result_ids: ~w(c6), answered_by: ~w(c6)),
                usage(
                  actor: "eva",
                  answered: true,
                  kind: :audit,
                  result_ids: ~w(c7),
                  answered_by: ~w(c7)
                )
              ],
              do: :ok = a.d.usage.record(s, entry)

          assert %{"c1" => [_, _] = two, "c3" => ["marta"]} =
                   found = Map.new(a.d.usage.answerers(s, nil, 0.5))

          assert Enum.all?(two, &(&1 in ~w(ana luis rosa)))
          assert Map.keys(found) |> Enum.sort() == ~w(c1 c3)
          assert Map.keys(Map.new(a.d.usage.answerers(s, day(11), 0.5))) == ~w(c3)
          assert a.d.usage.answerers(other_scope(a), nil, 0.5) == []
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
