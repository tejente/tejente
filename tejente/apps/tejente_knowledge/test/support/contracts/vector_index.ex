defmodule Tejente.Knowledge.Test.Contracts.VectorIndexContract do
  @moduledoc false

  # `indexed`, `remove_aliases` and `set_area`; `upsert`, `remove`, `nearest` and `models` are in
  # `QuestionGraphVectorContract`.
  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "VectorIndex rows of a claim" do
        test "CT6 says which of the ids have a row, each once" do
          a = vector_index(adapters())
          indexed = &Enum.sort(a.d.vectors.indexed(a.d.scope, &1))

          assert indexed.(["near", "nope", "far", "near"]) == ["far", "near"]
          assert indexed.(["nope"]) == []
          assert indexed.([]) == []
        end

        test "CT6 removes the alias rows of one claim and keeps its own wording" do
          a = adapters()
          claim_rows(a, :vectors)

          write(a, &(:ok = a.d.vectors.remove_aliases(&1, "c2")))

          assert a.d.vectors.indexed(a.d.scope, ~w(c2 c2#q1 c2#q2 c10 c10#q1)) |> Enum.sort() ==
                   ~w(c10 c10#q1 c2)
        end

        test "CT6 moves every row of one claim to its new area" do
          a = adapters()
          claim_rows(a, :vectors)

          write(a, &(:ok = a.d.vectors.set_area(&1, "c2", "projects", 2)))

          in_area = fn area, origins ->
            filter = %{areas: [area], origins: origins}
            a.d.vectors.nearest(a.d.scope, at_angle(0), 10, filter) |> ids() |> Enum.sort()
          end

          assert in_area.("projects", [:text]) == ~w(c2)
          assert in_area.("projects", [:alias]) == ~w(c2)
          assert in_area.("regulations", [:text]) == ~w(c10)
          assert in_area.("regulations", [:alias]) == ~w(c10)
        end

        test "CT6 keeps the order of the first save between equal scores" do
          a = adapters()

          write(a, fn tx ->
            for id <- ~w(c2 c10 c1),
                do: :ok = a.d.vectors.upsert(tx, id, at_angle(0), %{kind: :claim, model: "m"})

            :ok = a.d.vectors.upsert(tx, "c2", at_angle(0), %{kind: :claim, model: "m"})
          end)

          assert a.d.vectors.nearest(a.d.scope, at_angle(0), 5, %{}) |> ids() == ~w(c2 c10 c1)
        end

        test "CT6 discards what a failed transaction did to the rows" do
          a = adapters()
          claim_rows(a, :vectors)

          assert_raise RuntimeError, "boom", fn ->
            write(a, fn tx ->
              :ok = a.d.vectors.remove_aliases(tx, "c2")
              :ok = a.d.vectors.set_area(tx, "c10", "projects", 2)
              raise "boom"
            end)
          end

          assert length(a.d.vectors.indexed(a.d.scope, ~w(c2 c2#q1 c2#q2 c10 c10#q1))) == 5
          assert a.d.vectors.nearest(a.d.scope, at_angle(0), 5, %{areas: ["projects"]}) == []
        end

        test "CT6 keeps the rows of each network apart" do
          a = adapters()
          claim_rows(a, :vectors)
          b = %{a | d: %{a.d | scope: other_scope(a)}}

          assert a.d.vectors.indexed(b.d.scope, ~w(c2 c10)) == []
          claim_rows(b, :vectors)

          write(b, fn tx ->
            :ok = a.d.vectors.remove_aliases(tx, "c2")
            :ok = a.d.vectors.set_area(tx, "c10", "projects", 2)
          end)

          assert length(a.d.vectors.indexed(a.d.scope, ~w(c2 c2#q1 c2#q2 c10 c10#q1))) == 5
          assert a.d.vectors.nearest(a.d.scope, at_angle(0), 5, %{areas: ["projects"]}) == []
        end
      end
    end
  end
end
