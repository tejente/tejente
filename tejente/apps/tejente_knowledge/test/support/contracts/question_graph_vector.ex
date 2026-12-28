defmodule Tejente.Knowledge.Test.Contracts.QuestionGraphVectorContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims, Propose}
      alias Tejente.Knowledge.Disputes.Application.{Dispute, EscalateDisputes}
      alias Tejente.Knowledge.Gaps.Application.ReportGap
      alias Tejente.Knowledge.Graph.Application.Link
      alias Tejente.Knowledge.History.Application.{History, Trace}
      alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
      alias Tejente.Knowledge.Search.Application.{CheckEmbeddingModel, Explore, Search}
      alias Tejente.Knowledge.Shared.Domain.{DomainError, SuspicionCause, TargetKind}
      alias Tejente.Knowledge.Subscriptions.Application.{ListAreas, PurgeSubscriptions, Subscribe}
      alias Tejente.Knowledge.Test.Contracts.Scenario
      alias Tejente.Knowledge.Test.InMemory.ScriptedLlm

      describe "QuestionCache" do
        test "ST1 keeps the phrasings of a claim version" do
          a = adapters()
          :ok = a.d.questions.save(a.d.scope, "claim_1", 1, ["old?"])
          :ok = a.d.questions.save(a.d.scope, "claim_1", 1, ["new?", "newer?"])

          assert a.d.questions.get(a.d.scope, "claim_1", 1) == ["new?", "newer?"]
          assert a.d.questions.get(a.d.scope, "claim_1", 2) == nil
        end
      end

      # ───────────────────────── search ─────────────────────────

      describe "DependencyGraph" do
        test "ST1 adds an edge once" do
          a = adapters()
          add_edges(a, [dep("b", "a"), dep("b", "a")])
          assert a.d.graph.exists?(a.d.scope, dep("b", "a"))
          refute a.d.graph.exists?(a.d.scope, dep("b", "a", :uses))
          assert length(walk(a, "a", :down, 5)) == 1
        end

        test "ST1 walks breadth first, each node once" do
          a = diamond(adapters())
          down = walk(a, "a", :down, 10)
          assert Enum.map(down, &{&1.node, &1.depth}) == [{"b", 1}, {"c", 1}, {"d", 2}, {"e", 3}]
          assert Enum.at(down, 2).via == dep("d", "b")
        end

        test "ST1 limits direction, depth and types" do
          a = diamond(adapters())
          nodes = &Enum.map(walk(a, &1, &2, &3, &4), fn n -> n.node end)

          assert nodes.("d", :up, 10, nil) == ["b", "c", "a"]
          assert nodes.("b", :both, 1, nil) == ["a", "d"]
          assert nodes.("a", :down, 1, nil) == ["b", "c"]
          assert nodes.("a", :down, 10, [:depends_on]) == ["b", "c", "d"]
        end

        test "ST1 finds paths of the given types, inside the transaction too" do
          a = diamond(adapters())
          g = a.d.graph
          assert g.has_path?(a.d.scope, "e", "a", [:depends_on, :uses])
          refute g.has_path?(a.d.scope, "e", "a", [:depends_on])
          refute g.has_path?(a.d.scope, "a", "d", [:depends_on])
          refute g.has_path?(a.d.scope, "a", "a", [:depends_on])

          write(a, fn tx ->
            :ok = g.add(tx, dep("a", "z"))
            assert g.has_path?(tx, "d", "z", [:depends_on])
          end)
        end

        test "ST1 ends even with a cycle of other link types" do
          a = adapters()
          add_edges(a, [dep("a", "b", :uses), dep("b", "a", :uses)])
          refute a.d.graph.has_path?(a.d.scope, "a", "z", [:uses])
          assert Enum.map(walk(a, "a", :up, 100), & &1.node) == ["b"]
        end

        test "ST1 repoints a node, dropping self-loops and duplicates" do
          a = adapters()

          add_edges(a, [
            dep("old", "new"),
            dep("x", "old"),
            dep("x", "new"),
            dep("y", "old"),
            dep("old", "z")
          ])

          write(a, &a.d.graph.repoint(&1, "old", "new"))

          for gone <- [dep("old", "new"), dep("new", "new"), dep("x", "old"), dep("old", "z")],
              do: refute(a.d.graph.exists?(a.d.scope, gone))

          assert a |> walk("new", :down, 1) |> Enum.map(& &1.node) |> Enum.sort() == ["x", "y"]
          assert a.d.graph.exists?(a.d.scope, dep("new", "z"))
        end
      end

      describe "VectorIndex" do
        test "ST1 returns the k nearest with their cosine similarity" do
          a = vector_index(adapters())
          hits = a.d.vectors.nearest(a.d.scope, at_angle(0), 2, %{})
          assert ids(hits) == ["gap", "near"]
          assert_in_delta hd(hits).score, 1, 1.0e-6
          assert_in_delta Enum.at(hits, 1).score, :math.cos(:math.pi() / 18), 1.0e-6
        end

        test "ST1 filters by kind and area" do
          a = vector_index(adapters())
          near = &ids(a.d.vectors.nearest(a.d.scope, at_angle(0), 5, &1))

          assert near.(%{kinds: [:claim]}) == ["near", "far"]
          assert near.(%{areas: ["regulations"], kinds: [:claim]}) == ["far"]
          assert a.d.vectors.nearest(a.d.scope, at_angle(0), 5, %{areas: []}) == []
        end

        test "GA11 gives the nearest of each of several vectors in one read, as one by one" do
          a = vector_index(adapters())
          s = a.d.scope
          vectors = [at_angle(0), at_angle(9), at_angle(0)]

          for filter <- [
                %{},
                %{kinds: [:claim]},
                %{areas: ["regulations"], kinds: [:claim]},
                %{areas: []}
              ] do
            each = a.d.vectors.nearest_each(s, vectors, 2, filter)
            one = Enum.map(vectors, &a.d.vectors.nearest(s, &1, 2, filter))
            assert Enum.map(each, &ids/1) == Enum.map(one, &ids/1), inspect(filter)
          end

          assert a.d.vectors.nearest_each(s, [], 2, %{}) == []
          assert a.d.vectors.nearest_each(other_scope(a), [at_angle(0)], 2, %{}) == [[]]
        end

        test "ST1 replaces and removes entries, and reports the models in use" do
          a = vector_index(adapters())

          write(a, fn tx ->
            :ok =
              a.d.vectors.upsert(tx, "far", at_angle(1), %{
                area: "regulations",
                kind: :claim,
                model: "n"
              })

            :ok = a.d.vectors.remove(tx, "gap")
          end)

          assert ids(a.d.vectors.nearest(a.d.scope, at_angle(0), 5, %{})) == ["far", "near"]
          assert Enum.sort(a.d.vectors.models(a.d.scope)) == ["m", "n"]
          assert a.d.vectors.dimensions(a.d.scope) == length(at_angle(0))
        end
      end
    end
  end
end
