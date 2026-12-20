defmodule Tejente.Knowledge.Test.Contracts do
  @moduledoc """
  Contract tests: the behaviour every adapter of a
  port must have. `use Tejente.Knowledge.Test.Contracts` in a test module that defines

    * `adapters/0` — `%{d: %Deps{}, advance_days: (n -> any)}` over an empty
      store of a world with no areas or actors;
    * `scenario_stores/0` — store adapters to put over the in-memory ones in the
      scenarios (`%{}` keeps the in-memory ones).

  The in-memory adapters run it in A3 (`contract_test.exs`); the Ecto ones in B2.
  Every test description is prefixed by its R-id.
  """

  defmacro __using__(_opts) do
    quote do
      use Tejente.Knowledge.Test.Contracts.PersistenceContract
      use Tejente.Knowledge.Test.Contracts.ClaimGapDisputeContract
      use Tejente.Knowledge.Test.Contracts.OtherStoresContract
      use Tejente.Knowledge.Test.Contracts.QuestionGraphVectorContract
      use Tejente.Knowledge.Test.Contracts.LexicalIndexContract
      use Tejente.Knowledge.Test.Contracts.ScenariosContract
      use Tejente.Knowledge.Test.Contracts.WebReadsContract
      use Tejente.Knowledge.Test.Contracts.ImpactReadsContract
      use Tejente.Knowledge.Test.Contracts.PathReadsContract
      use Tejente.Knowledge.Test.Contracts.AreaReadsContract
      use Tejente.Knowledge.Test.Contracts.WorkCountContract
    end
  end
end

defmodule Tejente.Knowledge.Test.Contracts.PersistenceContract do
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

      describe "UnitOfWork" do
        test "TX4 returns the result of the work and keeps its writes" do
          a = adapters()

          result =
            a.d.uow.in_area(a.d.scope, "regulations", fn tx ->
              :ok = a.d.events.append(tx, [event("event_1")])
              7
            end)

          assert result == 7
          assert length(read(a)) == 1
        end

        test "TX4 discards every write when the work fails" do
          a = adapters()

          assert_raise RuntimeError, "boom", fn ->
            a.d.uow.in_area(a.d.scope, "regulations", fn tx ->
              :ok = a.d.events.append(tx, [event("event_1")])
              :ok = a.d.idempotency.save(tx, "propose:1", %{ok: true})
              raise "boom"
            end)
          end

          assert read(a) == []
          assert a.d.idempotency.get(a.d.scope, "propose:1") == nil
        end

        test "TX4 runs one writer per area at a time" do
          a = adapters()
          {:ok, trace} = Agent.start_link(fn -> [] end)

          Task.await_many([
            Task.async(fn -> timed_write(a, trace, "first", ["projects", "regulations"]) end),
            Task.async(fn -> timed_write(a, trace, "second", ["regulations", "projects"]) end)
          ])

          steps = Agent.get(trace, & &1)

          assert steps |> Enum.take(2) |> Enum.map(&(&1 |> String.split(" ") |> List.last())) == [
                   "in",
                   "out"
                 ]

          assert length(steps) == 4
        end

        test "TX4 accepts a write that locks no area" do
          a = adapters()
          assert a.d.uow.in_areas(a.d.scope, [], fn _tx -> "done" end) == "done"
        end
      end

      describe "EventStore" do
        test "ST1 reads events in the order they were appended, with their dates" do
          a = adapters()
          data = %{valid_until: at(), nested: [%{at: at()}], note: "x"}
          append(a, [event("event_2", data: data), event("event_1")])

          events = read(a)
          assert Enum.map(events, & &1.id) == ["event_2", "event_1"]
          assert hd(events) == event("event_2", data: data)
        end

        test "ST1 filters by stream, area, type and date" do
          a = adapters()
          later = ~U[2026-12-12 10:00:00Z]

          append(a, [
            event("event_1"),
            event("event_2", stream: "gap:gap_1", area: nil, type: "GapRegistered"),
            event("event_3", at: later, area: "projects")
          ])

          ids = &Enum.map(read(a, &1), fn e -> e.id end)

          assert ids.(%{stream: "gap:gap_1"}) == ["event_2"]
          assert ids.(%{area: "regulations"}) == ["event_1"]
          assert ids.(%{types: ["ClaimPublished"]}) == ["event_1", "event_3"]
          assert ids.(%{from: later}) == ["event_3"]
          assert ids.(%{until: at()}) == ["event_1", "event_2"]
        end

        test "ST1 reads the first event of each stream, optionally of some types" do
          assert_first_of(adapters())
        end

        test "ST1 reads more events than one page" do
          a = adapters()
          append(a, Enum.map(0..1000, &event("event_#{&1}")))
          assert length(read(a)) == 1001
        end
      end

      describe "IdempotencyStore" do
        test "ST1 returns the stored result with its dates" do
          a = adapters()
          assert a.d.idempotency.get(a.d.scope, "dispute:1") == nil

          a.d.uow.in_area(a.d.scope, "regulations", fn tx ->
            a.d.idempotency.save(tx, "dispute:1", %{id: "d", escalates_at: at()})
          end)

          assert a.d.idempotency.get(a.d.scope, "dispute:1") == %{id: "d", escalates_at: at()}
        end

        test "ST1 a second save in a transaction fails and rolls back its effects" do
          a = adapters()
          :ok = a.d.idempotency.save(a.d.scope, "propose:1", %{n: 1})

          error =
            assert_raise DomainError, fn ->
              a.d.uow.in_area(a.d.scope, "regulations", fn tx ->
                :ok = a.d.events.append(tx, [event("event_1")])
                a.d.idempotency.save(tx, "propose:1", %{n: 2})
              end)
            end

          assert error.code == :duplicate_request
          assert read(a) == []
          assert a.d.idempotency.get(a.d.scope, "propose:1") == %{n: 1}
        end

        test "ST1 a second save without a transaction keeps the first result" do
          a = adapters()
          :ok = a.d.idempotency.save(a.d.scope, "decide:1", %{n: 1})
          :ok = a.d.idempotency.save(a.d.scope, "decide:1", %{n: 2})
          assert a.d.idempotency.get(a.d.scope, "decide:1") == %{n: 1}
        end
      end

      # ───────────────────────── stores ─────────────────────────
    end
  end
end

defmodule Tejente.Knowledge.Test.Contracts.ClaimGapDisputeContract do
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

      describe "ClaimStore" do
        test "ST1 returns what was saved, with its dates" do
          a = adapters()

          c =
            claim("claim_1",
              valid_until: day(30),
              suspicion_causes: [SuspicionCause.new("claim_0", :change, "v2")]
            )

          save_claims(a, [c])
          assert a.d.claims.get(a.d.scope, "claim_1") == c
          assert a.d.claims.get(a.d.scope, "claim_9") == nil
        end

        test "ST1 reads its own writes inside a transaction" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.claims.save(tx, claim("claim_1"))
            assert a.d.claims.get(tx, "claim_1").id == "claim_1"
            assert ids(a.d.claims.get_many(tx, ["claim_1"])) == ["claim_1"]
            assert ids(a.d.claims.list(tx, %{})) == ["claim_1"]
          end)
        end

        test "ST1 getMany follows the order of the ids and skips unknown ones" do
          a = adapters()
          save_claims(a, [claim("claim_1"), claim("claim_2")])

          assert ids(a.d.claims.get_many(a.d.scope, ["claim_2", "claim_9", "claim_1"])) ==
                   ["claim_2", "claim_1"]

          assert a.d.claims.get_many(a.d.scope, []) == []
        end

        test "ST1 lists in the order claims were first saved, filtered" do
          a = adapters()

          save_claims(a, [
            claim("claim_1", valid_until: day(15)),
            claim("claim_2", area: "projects", state: :proposed),
            claim("claim_3", source: %{claim("x").source | location: "drive://b.pdf"})
          ])

          save_claims(a, [claim("claim_1", valid_until: day(15), version: 2)])
          list = &ids(a.d.claims.list(a.d.scope, &1))

          assert list.(%{}) == ["claim_1", "claim_2", "claim_3"]
          assert list.(%{area: "projects"}) == ["claim_2"]
          assert list.(%{states: [:active]}) == ["claim_1", "claim_3"]
          assert list.(%{expiring_before: day(16)}) == ["claim_1"]
          assert list.(%{expiring_before: day(15)}) == []
          assert list.(%{source_location: "drive://b.pdf"}) == ["claim_3"]
        end

        test "ST1 keeps how every claim was at each moment" do
          a = adapters()
          save_claims(a, [claim("claim_1"), claim("claim_2", area: "projects")])
          a.advance_days.(2)
          save_claims(a, [claim("claim_1", version: 2)])

          assert a.d.claims.get_at(a.d.scope, "claim_1", day(11)).version == 1
          assert a.d.claims.get_at(a.d.scope, "claim_1", day(12)).version == 2
          assert a.d.claims.get_at(a.d.scope, "claim_1", day(9)) == nil

          assert Enum.map(
                   a.d.claims.list_at(a.d.scope, "regulations", day(11)),
                   &{&1.id, &1.version}
                 ) ==
                   [{"claim_1", 1}]

          assert Enum.map(a.d.claims.list_at(a.d.scope, "regulations", day(13)), & &1.version) ==
                   [2]
        end

        test "ST1 the last of several saves at the same moment wins" do
          a = adapters()
          save_claims(a, [claim("claim_1"), claim("claim_1", version: 2)])
          now = a.d.clock.now(a.d.scope)
          assert a.d.claims.get_at(a.d.scope, "claim_1", now).version == 2
          assert Enum.map(a.d.claims.list_at(a.d.scope, "regulations", now), & &1.version) == [2]
        end
      end

      describe "GapStore" do
        test "ST1 saves, replaces and filters gaps" do
          a = adapters()
          gap_2 = gap("gap_2", area: nil, state: :proposed, proposal: "claim_1")

          write(a, fn tx ->
            :ok = a.d.gaps.save(tx, gap("gap_1"))
            :ok = a.d.gaps.save(tx, gap_2)
            :ok = a.d.gaps.save(tx, gap("gap_1", count: 2))
            assert a.d.gaps.get(tx, "gap_1").count == 2
          end)

          list = &ids(a.d.gaps.list(a.d.scope, &1))
          assert list.(%{}) == ["gap_1", "gap_2"]
          assert list.(%{area: "regulations"}) == ["gap_1"]
          assert list.(%{states: [:proposed], proposal: "claim_1"}) == ["gap_2"]
          assert a.d.gaps.get(a.d.scope, "gap_2") == gap_2
          assert a.d.gaps.get(a.d.scope, "gap_9") == nil
        end
      end

      describe "DisputeStore" do
        test "ST1 finds open disputes by either claim and those past their deadline" do
          a = adapters()
          dispute_2 = dispute("dispute_2", claim: "claim_3", escalates_at: day(12))

          write(a, fn tx ->
            :ok = a.d.disputes.save(tx, dispute("dispute_1", against: "claim_2"))
            :ok = a.d.disputes.save(tx, dispute_2)

            :ok =
              a.d.disputes.save(
                tx,
                dispute("dispute_3", claim: "claim_2", open: false, escalates_at: day(1))
              )

            assert ids(a.d.disputes.find_open_involving(tx, "claim_2")) == ["dispute_1"]
          end)

          assert ids(a.d.disputes.find_open_involving(a.d.scope, "claim_1")) == ["dispute_1"]
          assert ids(a.d.disputes.list_due(a.d.scope, day(12))) == ["dispute_2"]
          assert a.d.disputes.get(a.d.scope, "dispute_2") == dispute_2
        end
      end
    end
  end
end

defmodule Tejente.Knowledge.Test.Contracts.OtherStoresContract do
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

      describe "SubscriptionStore" do
        test "ST1 narrows by claim, area and query similarity" do
          a = adapters()

          save_subs(a, [
            sub("s1", %{claim: "claim_1"}),
            sub("s2", %{area: "regulations", tag: "prices"}),
            sub("s3", query(0))
          ])

          s = a.d.subscriptions
          assert ids(s.for_claim(a.d.scope, "claim_1")) == ["s1"]
          assert ids(s.for_area(a.d.scope, "regulations")) == ["s2"]
          assert ids(s.near_queries(a.d.scope, axis(0), 0.8)) == ["s3"]
          assert s.near_queries(a.d.scope, axis(1), 0.8) == []
          assert s.get(a.d.scope, "s3") == sub("s3", query(0))
        end

        test "ST1 finds the same target of the same recipient, whatever the vector" do
          a = adapters()
          save_subs(a, [sub("s1", query(0)), sub("s2", %{area: "regulations"})])

          same = fn recipient, target ->
            case a.d.subscriptions.find_same(a.d.scope, recipient, target) do
              nil -> nil
              found -> found.id
            end
          end

          assert same.("pedro", query(1)) == "s1"
          assert same.("pedro", query(0, ["projects"])) == nil
          assert same.("pedro", %{area: "regulations"}) == "s2"
          assert same.("pedro", %{area: "regulations", tag: "prices"}) == nil
          assert same.("marta", %{area: "regulations"}) == nil
        end

        test "ST1 removes one, and all that are past their end" do
          a = adapters()

          save_subs(a, [
            sub("s1", %{claim: "claim_1"}, until: day(11)),
            sub("s2", %{claim: "claim_1"}),
            sub("s3", %{claim: "claim_1"})
          ])

          removed =
            write(a, fn tx ->
              :ok = a.d.subscriptions.remove(tx, "s3")
              a.d.subscriptions.remove_expired(tx, day(11))
            end)

          assert removed == 1
          assert ids(a.d.subscriptions.for_claim(a.d.scope, "claim_1")) == ["s2"]
        end
      end

      describe "OutboxStore" do
        test "ST1 returns pending notices oldest first until they are marked delivered" do
          a = adapters()

          write(a, fn tx ->
            for id <- ["n2", "n1", "n3"], do: :ok = a.d.outbox.enqueue(tx, item(id))
          end)

          assert ids(a.d.outbox.pending(a.d.scope, 2)) == ["n2", "n1"]
          :ok = a.d.outbox.mark_delivered(a.d.scope, ["n2"])
          assert ids(a.d.outbox.pending(a.d.scope, 10)) == ["n1", "n3"]

          assert Map.take(hd(a.d.outbox.pending(a.d.scope, 1)), Map.keys(item("n1"))) ==
                   item("n1")
        end
      end

      describe "ImportJobStore" do
        test "ST1 lists pending and running jobs, oldest first" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.imports.save(tx, job("i1", :pending))
            :ok = a.d.imports.save(tx, job("i2", :running))
            :ok = a.d.imports.save(tx, job("i3", :failed))
            :ok = a.d.imports.save(tx, job("i1", :running))
          end)

          assert ids(a.d.imports.runnable(a.d.scope)) == ["i1", "i2"]
          assert a.d.imports.get(a.d.scope, "i3") == job("i3", :failed)
        end
      end

      describe "AreaGuideStore" do
        test "ST1 returns the most recent examples of the area, oldest first" do
          a = adapters()

          write(a, fn tx ->
            for text <- ["a", "b", "c"],
                do:
                  :ok =
                    a.d.guides.add_example(tx, "regulations", %{kind: :approved, claim_text: text})

            :ok = a.d.guides.add_example(tx, "projects", %{kind: :approved, claim_text: "z"})
          end)

          assert Enum.map(
                   a.d.guides.similar(a.d.scope, "regulations", "anything", 2),
                   & &1.claim_text
                 ) ==
                   ["b", "c"]
        end
      end

      describe "UsageLog" do
        test "ST1 filters by area, claim and date" do
          a = adapters()
          first = usage(areas: ["regulations"], vector: [1, 0], vector_model: "m")
          second = usage(at: day(12), result_ids: ["claim_1"])
          :ok = a.d.usage.record(a.d.scope, first)
          :ok = a.d.usage.record(a.d.scope, second)
          list = &a.d.usage.list(a.d.scope, &1)

          assert list.(%{}) == [first, second]
          assert list.(%{area: "regulations"}) == [first]
          assert list.(%{claim: "claim_1"}) == [second]
          assert list.(%{from: day(11)}) == [second]
          assert list.(%{until: day(11)}) == [first]
        end

        test "ST1 counts the answers each claim was part of since a date" do
          assert_answer_counts(adapters())
        end
      end
    end
  end
end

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
        end
      end
    end
  end
end

defmodule Tejente.Knowledge.Test.Contracts.LexicalIndexContract do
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

      describe "LexicalIndex" do
        test "NL1 counts the claims with an alias by area and visibility, without the marked ones" do
          a = adapters()

          save_claims(a, [
            claim("a", visibility: "internal"),
            claim("b", visibility: "role:director", state: :suspect),
            claim("c", visibility: "role:director")
          ])

          alias_row(a, "a#q1", "a")
          alias_row(a, "a#src", "a")
          alias_row(a, "b#q1", "b")
          alias_row(a, "c#none", "c")

          assert a.d.lexical.claims_with_aliases(a.d.scope, ["regulations"]) == [
                   %{area: "regulations", visibility: "internal", count: 1},
                   %{area: "regulations", visibility: "role:director", count: 1}
                 ]

          assert a.d.lexical.claims_with_aliases(a.d.scope, []) == []
        end

        test "ST4 matches whole words of the query, ranking by how many" do
          a = lexical_index(adapters())
          hits = a.d.lexical.search(a.d.scope, "lana en zona B", 5, %{})
          assert ids(hits) == ["norm", "wool"]
          assert Enum.map(hits, & &1.score) == [3, 1]
          assert a.d.lexical.search(a.d.scope, "ventil", 5, %{}) == []
        end

        test "ST4 ignores case, accents and punctuation" do
          a = lexical_index(adapters())
          assert ids(a.d.lexical.search(a.d.scope, "MAXIMA", 5, %{})) == ["norm"]
          assert ids(a.d.lexical.search(a.d.scope, "db he 0,41?", 5, %{})) == ["norm"]
          assert a.d.lexical.search(a.d.scope, "!?", 5, %{}) == []
        end

        test "ST4 filters, replaces, removes and cuts at k" do
          a = lexical_index(adapters())
          search = &a.d.lexical.search(a.d.scope, &1, &2, &3)

          assert ids(search.("lana zona", 5, %{areas: ["regulations"]})) == ["norm"]
          assert search.("zona", 5, %{kinds: [:note]}) == []
          assert length(search.("lana zona", 1, %{})) == 1

          write(a, fn tx ->
            :ok =
              a.d.lexical.upsert(tx, "wool", "Cubierta de EPDM.", %{
                area: "building-solutions",
                kind: :claim
              })

            :ok = a.d.lexical.remove(tx, "norm")
          end)

          assert search.("lana zona", 5, %{}) == []
          assert ids(search.("epdm", 5, %{})) == ["wool"]
        end
      end

      # ───────────────────────── scenarios ─────────────────────────
    end
  end
end

defmodule Tejente.Knowledge.Test.Contracts.WebReadsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "ClaimStore facets" do
        test "MG5 reads the area and visibility of the claims among some nodes" do
          a = adapters()

          save_claims(a, [
            claim("a"),
            claim("b", area: "projects", visibility: "role:partner")
          ])

          assert Enum.sort_by(a.d.claims.facets(a.d.scope, ["b", "project:x", "a"]), & &1.id) ==
                   [
                     %{id: "a", area: "regulations", visibility: "internal"},
                     %{id: "b", area: "projects", visibility: "role:partner"}
                   ]

          assert a.d.claims.facets(a.d.scope, []) == []
        end
      end

      describe "DependencyGraph walk order" do
        test "ST1 orders a level by the node it comes from, then by the age of the link" do
          a = adapters()

          # b's dependents are linked before a's, and a is walked before b
          add_edges(a, [
            dep("a", "root"),
            dep("b", "root"),
            dep("from-b", "b"),
            dep("from-a", "a"),
            dep("b", "a", :uses),
            dep("also-a", "a")
          ])

          assert Enum.map(walk(a, "root", :down, 5), &{&1.node, &1.depth}) ==
                   [{"a", 1}, {"b", 1}, {"from-a", 2}, {"also-a", 2}, {"from-b", 2}]

          assert Enum.map(walk(a, "a", :both, 1), & &1.node) == ["root", "from-a", "b", "also-a"]
        end
      end

      describe "DependencyGraph in_degrees" do
        test "MG5 counts each node's dependents by the area and visibility of the dependent" do
          a = adapters()

          save_claims(a, [
            claim("a"),
            claim("b"),
            claim("c", area: "projects", visibility: "role:partner"),
            claim("d"),
            claim("e", visibility: "public")
          ])

          # two links from b count once; external nodes are not claims; e has no dependents
          add_edges(a, [
            dep("b", "a"),
            dep("b", "a", :uses),
            dep("c", "a"),
            dep("d", "a", :applies),
            dep("project:x", "a", :uses),
            dep("d", "b")
          ])

          assert a.d.graph.in_degrees(a.d.scope, ["a", "b", "e"]) == %{
                   "a" => [
                     %{area: "projects", visibility: "role:partner", count: 1},
                     %{area: "regulations", visibility: "internal", count: 2}
                   ],
                   "b" => [%{area: "regulations", visibility: "internal", count: 1}]
                 }

          assert a.d.graph.in_degrees(a.d.scope, []) == %{}
        end
      end

      describe "ImportJobStore all" do
        test "WB10 PG4 lists every job of any status, newest first" do
          a = adapters()

          write(a, fn tx ->
            for {id, status} <- [{"i1", :done}, {"i2", :failed}, {"i3", :pending}],
                do: :ok = a.d.imports.save(tx, job(id, status))
          end)

          assert ids(a.d.imports.all(a.d.scope)) == ["i3", "i2", "i1"]
        end
      end

      describe "SubscriptionStore remove_for_recipient" do
        test "MB3 removes every subscription of one recipient and counts them" do
          a = adapters()

          write(a, fn tx ->
            for {id, who} <- [{"s1", "ana"}, {"s2", "ana"}, {"s3", "luis"}],
                do:
                  :ok =
                    a.d.subscriptions.save(
                      tx,
                      %Tejente.Knowledge.Subscriptions.Domain.Subscription{
                        id: id,
                        recipient: who,
                        target: %{claim: "c-" <> id},
                        until: day(25)
                      }
                    )
          end)

          removed = write(a, fn tx -> a.d.subscriptions.remove_for_recipient(tx, "ana") end)
          assert removed == 2
          assert a.d.subscriptions.get(a.d.scope, "s1") == nil
          assert %{id: "s3"} = a.d.subscriptions.get(a.d.scope, "s3")
        end
      end

      describe "SubscriptionStore for_recipient" do
        test "ST1 lists the subscriptions of one recipient, oldest first" do
          a = adapters()

          save_subs(a, [
            sub("s1", %{claim: "claim_1"}),
            sub("s2", %{area: "regulations"}, recipient: "marta"),
            sub("s3", %{area: "projects"})
          ])

          s = a.d.subscriptions
          assert ids(s.for_recipient(a.d.scope, "pedro")) == ["s1", "s3"]
          assert ids(s.for_recipient(a.d.scope, "marta")) == ["s2"]
          assert s.for_recipient(a.d.scope, "nobody") == []
        end
      end
    end
  end
end

defmodule Tejente.Knowledge.Test.Contracts.ScenariosContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      alias Tejente.Knowledge.Test.Contracts.ScenarioFlows, as: Flows

      describe "scenarios" do
        test "ST2 publishes, links, searches, changes, cascades and traces" do
          Flows.publishes_links_searches(scenario_stores())
        end

        test "ST2 answers a repeated request with the stored result" do
          Flows.answers_a_repeated_request(scenario_stores())
        end

        test "ST2 merges duplicates and moves their links" do
          Flows.merges_duplicates(scenario_stores())
        end

        test "ST2 disputes a claim, escalates and resolves it" do
          Flows.disputes_escalates_resolves(scenario_stores())
        end

        test "ST2 turns a reported question into a resolved gap" do
          Flows.reported_question_to_resolved_gap(scenario_stores())
        end

        test "ST2 notifies a subscribed query" do
          Flows.notifies_a_subscribed_query(scenario_stores())
        end

        test "ST2 imports pre-extracted claims for review" do
          Flows.imports_pre_extracted(scenario_stores())
        end

        test "ST2 warns, expires, and purges old subscriptions" do
          Flows.warns_expires_purges(scenario_stores())
        end

        test "ST2 explores: generated questions are cached and failed searches become predicted gaps" do
          Flows.explores(scenario_stores())
        end
      end
    end
  end
end

defmodule Tejente.Knowledge.Test.Contracts.Helpers do
  @moduledoc "Builders and helpers of the contract suite."
  import ExUnit.Assertions

  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Disputes.Domain.Dispute
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Ingest.Domain.ImportJob
  alias Tejente.Knowledge.Subscriptions.Domain.Subscription

  def req, do: "req-#{System.unique_integer([:positive, :monotonic])}"

  def assert_answer_counts(a) do
    for entry <- [
          usage(result_ids: ["claim_1", "claim_2"], answered: true),
          usage(result_ids: ["claim_1"], answered: true, at: day(12)),
          usage(result_ids: ["claim_1"], answered: false),
          usage(result_ids: ["claim_1"], answered: true, kind: :audit)
        ],
        do: :ok = a.d.usage.record(a.d.scope, entry)

    assert a.d.usage.answer_counts(a.d.scope, day(1)) == %{"claim_1" => 2, "claim_2" => 1}
    assert a.d.usage.answer_counts(a.d.scope, day(11)) == %{"claim_1" => 1}
  end

  def assert_first_of(a) do
    append(a, [
      event("event_1", stream: "claim:a", type: "SourceCaptured"),
      event("event_2", stream: "claim:a", type: "ProposalCreated"),
      event("event_3", stream: "claim:b", type: "ProposalCreated"),
      event("event_4", stream: "claim:b", type: "ProposalCreated")
    ])

    first = &(a.d.events.first_of(a.d.scope, &1, &2) |> Map.new(fn {k, e} -> {k, e.id} end))

    assert first.(["claim:a", "claim:b", "claim:c"], nil) ==
             %{"claim:a" => "event_1", "claim:b" => "event_3"}

    assert first.(["claim:a"], ["ProposalCreated"]) == %{"claim:a" => "event_2"}
    assert first.([], nil) == %{}
  end

  def day(n), do: DateTime.new!(Date.new!(2026, 12, n), ~T[10:00:00], "Etc/UTC")
  def at, do: ~U[2026-12-10 10:00:00Z]

  def ids(items), do: Enum.map(items, & &1.id)

  @doc "A write that holds its areas for 30 ms, recording when it enters and leaves."
  def timed_write(a, trace, name, areas) do
    a.d.uow.in_areas(a.d.scope, areas, fn _tx ->
      Agent.update(trace, &(&1 ++ ["#{name} in"]))
      Process.sleep(30)
      Agent.update(trace, &(&1 ++ ["#{name} out"]))
    end)
  end

  def write(a, work), do: a.d.uow.in_area(a.d.scope, "regulations", work)

  def event(id, fields \\ []) do
    Map.merge(
      %{
        id: id,
        type: "ClaimPublished",
        at: at(),
        actor: "luis",
        area: "regulations",
        stream: "claim:claim_1",
        data: %{}
      },
      Map.new(fields)
    )
  end

  def append(a, events), do: write(a, &a.d.events.append(&1, events))
  def read(a, filter \\ %{}), do: a.d.events.read(a.d.scope, filter) |> Enum.to_list()

  def claim(id, fields \\ []) do
    struct!(
      Claim,
      Keyword.merge(
        [
          id: id,
          version: 1,
          text: "Text of #{id}",
          type: :fact,
          kind: :claim,
          area: "regulations",
          context: ["project:x"],
          scope: %{country: "ES"},
          owner: "role:technical-architect",
          source: %{
            mode: :hybrid,
            location: "drive://a.pdf",
            excerpt_fingerprint: "sha256:1",
            captured_at: day(1)
          },
          valid_from: day(1),
          state: :active,
          suspicion_causes: [],
          visibility: "internal",
          author: "pedro",
          origin: :manual
        ],
        fields
      )
    )
  end

  def save_claims(a, claims),
    do: write(a, fn tx -> for c <- claims, do: :ok = a.d.claims.save(tx, c) end)

  def gap(id, fields \\ []) do
    struct!(
      Gap,
      Keyword.merge(
        [
          id: id,
          question: "?",
          vector: [1, 0],
          vector_model: "m",
          area: "regulations",
          kind: :real,
          state: :open,
          requesters: ["pedro"],
          count: 1
        ],
        fields
      )
    )
  end

  def dispute(id, fields \\ []) do
    struct!(
      Dispute,
      Keyword.merge(
        [
          id: id,
          claim: "claim_1",
          type: :doubtful,
          reasons: ["why"],
          reporters: ["pedro"],
          previous_state: :active,
          escalates_at: day(20),
          escalation_level: 0,
          open: true
        ],
        fields
      )
    )
  end

  @doc "Unit vector along one axis, sized like the test embedder."
  def axis(i), do: for(n <- 0..63, do: if(n == i, do: 1.0, else: 0.0))

  @doc "Unit vector in the first two axes, sized like the test embedder."
  def at_angle(degrees) do
    r = degrees * :math.pi() / 180
    [:math.cos(r), :math.sin(r)] ++ List.duplicate(0.0, 62)
  end

  def query(i, areas \\ nil) do
    base = %{query: "wool", vector: axis(i), model: "m"}
    if areas, do: Map.put(base, :areas, areas), else: base
  end

  def sub(id, target, fields \\ []),
    do:
      struct!(
        Subscription,
        Keyword.merge(
          [id: id, recipient: "pedro", target: target, events: [:change], until: day(20)],
          fields
        )
      )

  def save_subs(a, subs),
    do: write(a, fn tx -> for s <- subs, do: :ok = a.d.subscriptions.save(tx, s) end)

  def item(id),
    do: %{
      id: id,
      recipient: "luis",
      summary: id,
      enqueued_at: day(10),
      about: "claim_1",
      event: %{
        id: "event_1",
        type: "ClaimPublished",
        at: day(10),
        actor: "pedro",
        stream: "claim:claim_1",
        data: %{at: day(1)}
      }
    }

  def job(id, status),
    do: %ImportJob{
      id: id,
      area: "regulations",
      actor: "luis",
      mode: :once,
      status: status,
      location: "drive://a.pdf",
      context: [],
      next_segment: 0,
      segments: [%{text: "x"}],
      counts: %{proposed: 0, duplicates: 0, updates: 0, deviated: 0, dropped: 0},
      attempts: 0,
      created_at: day(10)
    }

  def usage(fields \\ []),
    do:
      Map.merge(
        %{at: day(10), actor: "pedro", question: "q", answered: false, result_ids: []},
        Map.new(fields)
      )

  def dep(from, to, type \\ :depends_on), do: %{from: from, to: to, type: type}

  def add_edges(a, edges),
    do: write(a, fn tx -> for e <- edges, do: :ok = a.d.graph.add(tx, e) end)

  @doc "b and c depend on a; d depends on b and c; e uses d."
  def diamond(a) do
    add_edges(a, [
      dep("b", "a"),
      dep("c", "a"),
      dep("d", "b"),
      dep("d", "c"),
      dep("e", "d", :uses)
    ])

    a
  end

  def walk(a, start, direction, depth, types \\ nil),
    do: a.d.graph.walk(a.d.scope, start, %{direction: direction, depth: depth, types: types})

  def vector_index(a) do
    write(a, fn tx ->
      :ok =
        a.d.vectors.upsert(tx, "far", at_angle(80), %{
          area: "regulations",
          kind: :claim,
          model: "m"
        })

      :ok =
        a.d.vectors.upsert(tx, "near", at_angle(10), %{area: "projects", kind: :claim, model: "m"})

      :ok = a.d.vectors.upsert(tx, "gap", at_angle(0), %{kind: :gap, model: "m"})
    end)

    a
  end

  def alias_row(a, id, claim_id, area \\ "regulations") do
    write(a, fn tx ->
      :ok =
        a.d.lexical.upsert(tx, id, "words", %{
          area: area,
          kind: :claim,
          claim_id: claim_id,
          origin: :alias,
          version: 1
        })
    end)
  end

  def lexical_index(a) do
    write(a, fn tx ->
      :ok =
        a.d.lexical.upsert(
          tx,
          "wool",
          "Fachada ventilada: aislamiento de lana mineral, 8 cm.",
          %{area: "building-solutions", kind: :claim}
        )

      :ok =
        a.d.lexical.upsert(tx, "norm", "CTE DB-HE: transmitancia máxima 0.41 en zona B.", %{
          area: "regulations",
          kind: :claim
        })
    end)

    a
  end
end

defmodule Tejente.Knowledge.Test.Contracts.Scenario do
  @moduledoc """
  A few complete flows through the use cases, so
  that adapters are also checked working together. Areas and actors of their
  own; `stores` are put over the in-memory adapters.
  """
  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Subscriptions.Application.DeliverNotices
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Clock, Notifier}

  @norm "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @owner %{"regulations" => "luis", "building" => "ana", "projects" => "marta"}

  def norm, do: @norm
  def wool, do: @wool

  def areas do
    [
      %Area{
        id: "regulations",
        owner: "role:architect",
        policy: Fixture.policy(level: :protected, ttl: "P6M", escalation_deadline: "P7D")
      },
      %Area{
        id: "building",
        owner: "role:manager",
        steward: "role:quality",
        policy: Fixture.policy(ttl: "P1Y")
      },
      %Area{id: "projects", owner: "role:partner", policy: Fixture.policy(level: :open)}
    ]
  end

  def actors do
    [
      %{id: "luis", kind: :person, roles: ["role:architect"]},
      %{id: "ana", kind: :person, roles: ["role:manager"]},
      %{id: "marta", kind: :person, roles: ["role:partner"]},
      %{id: "pedro", kind: :person, roles: ["role:employee"]},
      %{id: "eva", kind: :person, roles: ["role:auditor"]}
    ]
  end

  def new(stores) do
    w = Fixture.setup(areas: areas(), actors: actors())
    %{d: struct!(w.d, stores), env: w.env}
  end

  def advance_days(s, n), do: Clock.advance_days(s.env, n)

  def proposal(area, text, fields \\ []) do
    Map.merge(
      %{
        request_id: Fixture.req(),
        type: :new,
        area: area,
        text: text,
        source: %{location: "drive://minutes.pdf", excerpt: text, official: true}
      },
      Map.new(fields)
    )
  end

  def decide_on(s, actor, id, action, fields \\ []) do
    cmd = Map.merge(%{request_id: Fixture.req(), ids: [id], action: action}, Map.new(fields))
    {:ok, %{results: [result]}} = Decide.run(s.d, actor, cmd)
    result
  end

  @doc "Proposes and, if queued, approves. Returns the claim id."
  def publish(s, area, text, fields \\ []) do
    owner = Map.fetch!(@owner, area)
    {:ok, r} = Propose.run(s.d, owner, proposal(area, text, fields))

    if r.status == :queued do
      %{ok: true} = decide_on(s, owner, r.claim_id, :approve)
    end

    r.claim_id
  end

  def state_of(s, id), do: s.d.claims.get(s.d.scope, id).state

  def notices_for(s, recipient) do
    {:ok, _} = DeliverNotices.run(s.d)

    s.env
    |> Notifier.to(recipient)
    |> Enum.flat_map(fn x -> Enum.map(x.notice.items, & &1.summary) end)
  end

  def events(s), do: s.d.events.read(s.d.scope, %{}) |> Enum.map(& &1.type)
end

defmodule Tejente.Knowledge.Test.Contracts.ScenarioFlows do
  @moduledoc "The bodies of the contract scenarios, one function each."
  import ExUnit.Assertions
  import Tejente.Knowledge.Test.Contracts.Helpers

  alias Tejente.Knowledge.Claims.Application.{ExpireClaims, Propose}
  alias Tejente.Knowledge.Disputes.Application.{Dispute, EscalateDisputes}
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.History.Application.{History, Trace}
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Search.Application.{CheckEmbeddingModel, Explore, Search}
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Subscriptions.Application.{ListAreas, PurgeSubscriptions, Subscribe}
  alias Tejente.Knowledge.Test.Contracts.Scenario
  alias Tejente.Knowledge.Test.InMemory.ScriptedLlm

  @doc "publishes, links, searches, changes, cascades and traces"
  def publishes_links_searches(stores) do
    s = Scenario.new(stores)
    norm = Scenario.publish(s, "regulations", Scenario.norm())
    wool = Scenario.publish(s, "building", Scenario.wool())

    {:ok, _} =
      Link.run(s.d, "ana", %{request_id: req(), from: wool, to: norm, type: :depends_on})

    {:ok, _} =
      Link.run(s.d, "ana", %{
        request_id: req(),
        from: "project:benimaclet",
        to: wool,
        type: :applies
      })

    {:ok, found} = Search.run(s.d, "pedro", %{question: Scenario.wool()})
    assert found.answered
    assert %{id: ^wool, state: :active, matched_by: [:meaning, :terms]} = hd(found.results)

    Scenario.advance_days(s, 1)

    Scenario.publish(
      s,
      "regulations",
      "CTE DB-HE: maximum transmittance in zone B is 0.35.",
      type: :change,
      about: norm
    )

    assert Scenario.state_of(s, wool) == :suspect
    assert Enum.any?(Scenario.notices_for(s, "role:manager"), &(&1 =~ "needs review"))

    {:ok, traced} = Trace.run(s.d, "luis", %{id: norm})
    assert Enum.map(traced.nodes, & &1.id) == [wool, "project:benimaclet"]

    {:ok, past} = History.run(s.d, "luis", %{id: wool, at: ~U[2026-12-10 10:00:00Z]})
    assert %{id: ^wool, state: :active} = past.claim
    {:ok, norm_history} = History.run(s.d, "luis", %{id: norm})
    assert length(norm_history.entries) > 1

    assert %{ok: true} = Scenario.decide_on(s, "ana", wool, :renew)
    assert Scenario.state_of(s, wool) == :active
    assert %{ok: true} = Scenario.decide_on(s, "luis", norm, :archive, reason: "Repealed")
    assert Scenario.state_of(s, wool) == :suspect
    {:ok, again} = Search.run(s.d, "pedro", %{question: Scenario.norm()})
    refute norm in Enum.map(again.results, & &1.id)

    {:ok, areas} = ListAreas.run(s.d, "pedro", %{})
    assert Enum.find(areas, &(&1.id == "building")).counts.suspect == 1
    assert CheckEmbeddingModel.run(s.d) == :ok
  end

  @doc "answers a repeated request with the stored result"
  def answers_a_repeated_request(stores) do
    s = Scenario.new(stores)
    cmd = Scenario.proposal("projects", Scenario.wool())
    {:ok, first} = Propose.run(s.d, "marta", cmd)
    assert Propose.run(s.d, "marta", cmd) == {:ok, first}
    assert length(s.d.claims.list(s.d.scope, %{})) == 1
  end

  @doc "merges duplicates and moves their links"
  def merges_duplicates(stores) do
    s = Scenario.new(stores)
    wool = Scenario.publish(s, "building", Scenario.wool())
    copy = Scenario.publish(s, "building", "Facades in zone B take 8 cm of mineral wool.")

    {:ok, _} =
      Link.run(s.d, "ana", %{request_id: req(), from: "project:x", to: copy, type: :uses})

    {:ok, _} =
      Dispute.run(s.d, "pedro", %{
        request_id: req(),
        id: copy,
        type: :duplicate,
        against: wool,
        reason: "Same thing"
      })

    assert %{ok: true} = Scenario.decide_on(s, "ana", copy, :merge, merge_into: wool)

    {:ok, traced} = Trace.run(s.d, "ana", %{id: wool})
    assert Enum.map(traced.nodes, & &1.id) == ["project:x"]
    assert Enum.any?(Scenario.notices_for(s, "pedro"), &(&1 =~ "merged into"))
  end

  @doc "disputes a claim, escalates and resolves it"
  def disputes_escalates_resolves(stores) do
    s = Scenario.new(stores)
    wool = Scenario.publish(s, "building", Scenario.wool())

    {:ok, %{dispute_id: dispute_id}} =
      Dispute.run(s.d, "pedro", %{
        request_id: req(),
        id: wool,
        type: :doubtful,
        reason: "6 cm on site."
      })

    assert Scenario.state_of(s, wool) == :disputed
    {:ok, found} = Search.run(s.d, "pedro", %{question: Scenario.wool()})
    assert hd(found.results).notice =~ "6 cm on site."

    Scenario.advance_days(s, 15)
    {:ok, %{escalated: escalated}} = EscalateDisputes.run(s.d)
    assert [%{dispute: ^dispute_id, level: 1, to: "role:quality"}] = escalated

    assert %{ok: true} = Scenario.decide_on(s, "ana", dispute_id, :approve)
    assert Scenario.state_of(s, wool) == :active
  end

  @doc "turns a reported question into a resolved gap"
  def reported_question_to_resolved_gap(stores) do
    s = Scenario.new(stores)

    {:ok, _} =
      Subscribe.run(s.d, "pedro", %{request_id: req(), target: %{area: "building"}})

    question = "Which stone supplier in Castellón?"

    {:ok, %{gap_id: gap_id}} =
      ReportGap.run(s.d, "pedro", %{
        request_id: req(),
        question: question,
        suggested_area: "building"
      })

    {:ok, again} = ReportGap.run(s.d, "marta", %{request_id: req(), question: question})
    assert %{gap_id: ^gap_id, is_new: false, count: 2} = again

    {:ok, _} =
      Dispute.run(s.d, "marta", %{
        request_id: req(),
        id: Scenario.publish(s, "building", Scenario.wool()),
        type: :doubtful,
        reason: "?"
      })

    {:ok, %{review: review}} = Explore.run(s.d, "ana", %{mode: :to_review})

    assert review.totals == %{
             proposals: 0,
             disputes: 1,
             gaps: 1,
             predicted: 0,
             skill_versions: 0,
             pointers: 0,
             pointer_revisions: 0
           }

    {:ok, popular} = Explore.run(s.d, "ana", %{mode: :popular})
    assert %{gap_id: ^gap_id} = hd(popular.items)

    answer =
      Scenario.publish(s, "building", "Stone supplier in Castellón: Piedras Sur.",
        resolves_gap: gap_id
      )

    assert %{state: :resolved, proposal: ^answer} = s.d.gaps.get(s.d.scope, gap_id)
    assert Enum.any?(Scenario.notices_for(s, "marta"), &(&1 =~ "now has an answer"))

    assert Enum.any?(
             Scenario.notices_for(s, "pedro"),
             &(&1 =~ "Changed" or &1 =~ answer)
           )
  end

  @doc "notifies a subscribed query"
  def notifies_a_subscribed_query(stores) do
    s = Scenario.new(stores)

    for _ <- 1..2,
        do:
          {:ok, _} =
            Subscribe.run(s.d, "pedro", %{
              request_id: req(),
              target: %{query: Scenario.wool()}
            })

    Scenario.publish(s, "building", Scenario.wool())

    assert length(Scenario.notices_for(s, "pedro")) == 1
  end

  @doc "imports pre-extracted claims for review"
  def imports_pre_extracted(stores) do
    s = Scenario.new(stores)
    excerpt = "Roofs use a 1.5 mm EPDM membrane."

    {:ok, result} =
      Ingest.run(s.d, "ana", %{
        request_id: req(),
        area: "building",
        mode: :pre_extracted,
        source: %{location: "drive://roofs.pdf"},
        claims: [
          %{
            text: excerpt,
            excerpt: excerpt,
            excerpt_fingerprint: TargetKind.fingerprint(excerpt)
          }
        ]
      })

    assert result.status == :queued

    {:ok, run} = RunImports.run(s.d)
    assert length(run.finished) == 1
    [candidate] = s.d.claims.list(s.d.scope, %{states: [:proposed]})
    assert %{origin: :local, text: ^excerpt} = candidate

    assert %{ok: true} = Scenario.decide_on(s, "ana", candidate.id, :approve)

    assert [%{kind: :approved, claim_text: ^excerpt}] =
             s.d.guides.similar(s.d.scope, "building", excerpt, 5)

    assert RunImports.run(s.d) == {:ok, %{finished: [], failed: [], pending: []}}
  end

  @doc "warns, expires, and purges old subscriptions"
  def warns_expires_purges(stores) do
    s = Scenario.new(stores)
    norm = Scenario.publish(s, "regulations", Scenario.norm())
    {:ok, _} = Subscribe.run(s.d, "pedro", %{request_id: req(), target: %{claim: norm}})

    Scenario.advance_days(s, 175)
    assert {:ok, %{warned: [^norm]}} = ExpireClaims.run(s.d)
    assert {:ok, %{warned: []}} = ExpireClaims.run(s.d)
    Scenario.advance_days(s, 10)
    assert {:ok, %{expired: [^norm]}} = ExpireClaims.run(s.d)

    assert PurgeSubscriptions.run(s.d) == {:ok, %{removed: 1}}
  end

  @doc "explores: generated questions are cached and failed searches become predicted gaps"
  def explores(stores) do
    s = Scenario.new(stores)
    Scenario.publish(s, "building", Scenario.wool())

    ScriptedLlm.respond(s.env, fn _ ->
      %{"questions" => [%{"index" => 0, "question" => Scenario.wool()}]}
    end)

    {:ok, first} = Explore.run(s.d, "ana", %{mode: :answerable})
    ScriptedLlm.respond(s.env, fn _ -> raise "must come from the cache" end)
    assert Explore.run(s.d, "ana", %{mode: :answerable}) == {:ok, first}

    # ADR-036: one failed search is not a gap; the same question twice is.
    {:ok, _} = Search.run(s.d, "pedro", %{question: "Who signs the final certificate?"})
    {:ok, _} = Search.run(s.d, "ana", %{question: "Who signs the final certificate?"})
    {:ok, gaps} = Explore.run(s.d, "ana", %{mode: :likely_gaps})

    assert [%{question: "Who signs the final certificate?", gap_kind: :predicted}] =
             gaps.items

    assert "GapPredicted" in Scenario.events(s)
  end
end

defmodule Tejente.Knowledge.Test.Contracts.PathReadsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "DependencyGraph frontier" do
        test "MG6 gives the links of the types asked from some claims to claims, with the far end's area" do
          a = adapters()

          save_claims(a, [
            claim("a"),
            claim("b", area: "projects", visibility: "role:partner"),
            claim("c"),
            claim("d")
          ])

          add_edges(a, [
            dep("a", "b"),
            dep("a", "b", :uses),
            dep("a", "project:x", :uses),
            dep("c", "a", :applies),
            dep("project:x", "a", :uses),
            dep("d", "c")
          ])

          frontier = fn nodes, direction, types ->
            a.d.scope
            |> a.d.graph.frontier(nodes, direction, types)
            |> Enum.sort_by(&{&1.from, &1.to, &1.type})
          end

          partner = %{area: "projects", visibility: "role:partner"}
          internal = %{area: "regulations", visibility: "internal"}

          assert frontier.(["a", "d"], :up, nil) == [
                   Map.merge(dep("a", "b"), partner),
                   Map.merge(dep("a", "b", :uses), partner),
                   Map.merge(dep("d", "c"), internal)
                 ]

          assert frontier.(["a", "d"], :down, nil) == [
                   Map.merge(dep("c", "a", :applies), internal)
                 ]

          assert frontier.(["a"], :up, [:uses]) == [Map.merge(dep("a", "b", :uses), partner)]
          assert frontier.([], :up, nil) == []
        end
      end
    end
  end
end

defmodule Tejente.Knowledge.Test.Contracts.ImpactReadsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "DependencyGraph reach" do
        test "MG12 reaches what the walk down reaches, as ids only" do
          a = adapters()

          add_edges(a, [
            dep("a", "root"),
            dep("b", "root", :uses),
            dep("c", "a"),
            dep("project:x", "a", :applies),
            dep("root", "c")
          ])

          reach = fn types, depth ->
            a.d.scope |> a.d.graph.reach("root", types, depth) |> Enum.sort()
          end

          assert reach.(nil, 10) == ["a", "b", "c", "project:x"]
          assert reach.([:depends_on, :uses], 10) == ["a", "b", "c"]
          assert reach.(nil, 1) == ["a", "b"]
        end
      end

      describe "DependencyGraph area_link_counts" do
        test "MG1 counts the links between areas by the area and visibility of both ends" do
          a = adapters()

          save_claims(a, [
            claim("a"),
            claim("b", area: "projects", visibility: "role:partner"),
            claim("c", area: "building"),
            claim("d", visibility: "public"),
            claim("e", area: "projects", visibility: "role:partner")
          ])

          # two links from b to a count twice; a-d stays in one area; an external node is no claim
          add_edges(a, [
            dep("b", "a"),
            dep("b", "a", :uses),
            dep("e", "a", :translates),
            dep("c", "a", :uses),
            dep("c", "d", :applies),
            dep("a", "d"),
            dep("project:x", "a", :uses),
            dep("a", "project:y")
          ])

          pair = fn from, from_visibility, to, to_visibility, count ->
            %{
              from_area: from,
              from_visibility: from_visibility,
              to_area: to,
              to_visibility: to_visibility,
              count: count
            }
          end

          assert a.d.graph.area_link_counts(a.d.scope, nil) == [
                   pair.("building", "internal", "regulations", "internal", 1),
                   pair.("building", "internal", "regulations", "public", 1),
                   pair.("projects", "role:partner", "regulations", "internal", 3)
                 ]

          assert a.d.graph.area_link_counts(a.d.scope, [:applies, :translates]) == [
                   pair.("building", "internal", "regulations", "public", 1),
                   pair.("projects", "role:partner", "regulations", "internal", 1)
                 ]
        end
      end

      describe "ClaimStore count_by_area" do
        test "MG12 counts the claims of each area in each of the states asked for" do
          a = adapters()

          save_claims(a, [
            claim("a"),
            claim("b"),
            claim("c", state: :suspect),
            claim("d", state: :archived),
            claim("e", area: "projects", visibility: "role:partner")
          ])

          assert a.d.claims.count_by_area(a.d.scope, [:active, :suspect]) == [
                   %{area: "projects", state: :active, count: 1},
                   %{area: "regulations", state: :active, count: 2},
                   %{area: "regulations", state: :suspect, count: 1}
                 ]
        end
      end

      describe "ClaimStore count_by_access" do
        test "MG12 counts claims by area, visibility and owner, and nothing else" do
          a = adapters()

          save_claims(a, [
            claim("a", area: "ops", owner: "ana", visibility: "internal"),
            claim("b", area: "ops", owner: "ana", visibility: "internal"),
            claim("c", area: "legal", owner: "luis", visibility: "public")
          ])

          assert a.d.scope
                 |> a.d.claims.count_by_access(["a", "b", "c", "project:x"])
                 |> Enum.sort_by(& &1.area) == [
                   %{area: "legal", visibility: "public", owner: "luis", count: 1},
                   %{area: "ops", visibility: "internal", owner: "ana", count: 2}
                 ]

          assert a.d.claims.count_by_access(a.d.scope, []) == []
        end
      end
    end
  end
end

defmodule Tejente.Knowledge.Test.Contracts.WorkCountContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "WorkStore count_by_area" do
        test "DG15 counts the works of the areas in the given states, by area" do
          a = adapters()

          work = fn id, area, state ->
            struct!(Tejente.Knowledge.Work.Domain.Work,
              id: id,
              area: area,
              title: id,
              state: state,
              author: "marta",
              created_at: day(1),
              updated_at: day(1)
            )
          end

          works = [
            work.("w1", "regulations", :open),
            work.("w2", "regulations", :in_progress),
            work.("w3", "regulations", :blocked),
            work.("w4", "regulations", :done),
            work.("w5", "projects", :open),
            work.("w6", "building", :open)
          ]

          write(a, fn tx -> for w <- works, do: :ok = a.d.work.save(tx, w) end)

          states = [:open, :in_progress, :blocked]

          assert a.d.work.count_by_area(a.d.scope, ["regulations", "projects"], states) ==
                   %{"regulations" => 3, "projects" => 1}

          assert a.d.work.count_by_area(a.d.scope, [], states) == %{}
        end
      end
    end
  end
end

defmodule Tejente.Knowledge.Test.Contracts.AreaReadsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "ClaimStore count_by_group" do
        test "MG3 counts the claims of the areas by area, tag and visibility, with their states" do
          a = adapters()

          save_claims(a, [
            claim("a", tags: ["roof", "walls"]),
            claim("b", tags: ["roof"], state: :suspect),
            claim("c", tags: ["roof"], visibility: "role:partner"),
            claim("d", tags: []),
            claim("e", state: :archived),
            claim("f", area: "projects", tags: ["roof", "roof"]),
            claim("g", area: "building", tags: ["roof"])
          ])

          row = fn area, tag, visibility, states ->
            %{
              area: area,
              tag: tag,
              visibility: visibility,
              count: states |> Map.values() |> Enum.sum(),
              counts_by_state: states
            }
          end

          assert a.d.claims.count_by_group(a.d.scope, ["regulations", "projects"], :tag) == [
                   row.("projects", "roof", "internal", %{active: 1}),
                   row.("regulations", nil, "internal", %{active: 1, archived: 1}),
                   row.("regulations", "roof", "internal", %{active: 1, suspect: 1}),
                   row.("regulations", "roof", "role:partner", %{active: 1}),
                   row.("regulations", "walls", "internal", %{active: 1})
                 ]

          assert a.d.claims.count_by_group(a.d.scope, ["regulations"], :area) == [
                   row.("regulations", nil, "internal", %{active: 2, suspect: 1, archived: 1}),
                   row.("regulations", nil, "role:partner", %{active: 1})
                 ]

          assert a.d.claims.count_by_group(a.d.scope, [], :tag) == []
        end
      end

      describe "ClaimStore members" do
        test "MG4 lists the claims of the areas in a tag or without one, with what decides who sees them" do
          a = adapters()

          save_claims(a, [
            claim("a", tags: ["roof", "walls"]),
            claim("b", tags: ["roof"], state: :suspect, visibility: "role:partner"),
            claim("c", tags: []),
            claim("d"),
            claim("e", tags: ["roof"], state: :archived),
            claim("f", area: "projects", tags: ["roof"]),
            claim("g", area: "building", tags: ["roof"])
          ])

          members = fn areas, tag ->
            a.d.claims.members(a.d.scope, areas, tag, [:active, :suspect])
          end

          assert members.(["regulations", "projects"], "roof") == [
                   %{id: "a", area: "regulations", visibility: "internal", state: :active},
                   %{id: "b", area: "regulations", visibility: "role:partner", state: :suspect},
                   %{id: "f", area: "projects", visibility: "internal", state: :active}
                 ]

          assert Enum.map(members.(["regulations"], nil), & &1.id) == ["c", "d"]
          assert Enum.map(members.(["regulations"], :any), & &1.id) == ["a", "b", "c", "d"]
          assert members.([], :any) == []
        end
      end

      describe "DependencyGraph group_link_counts" do
        test "MG3 counts the links of the areas' claims by the group of both ends" do
          a = adapters()

          save_claims(a, [
            claim("a", tags: ["roof"]),
            claim("b", tags: ["walls", "roof"]),
            claim("c", tags: ["walls"], visibility: "role:partner"),
            claim("d"),
            claim("p", area: "projects", tags: ["roof"]),
            claim("q", area: "building")
          ])

          add_edges(a, [
            # within one tag, so no line: only b's other tag counts
            dep("b", "a"),
            dep("c", "a"),
            dep("c", "a", :uses),
            dep("d", "c"),
            # out of and into the area, and between two areas outside it
            dep("a", "p"),
            dep("q", "b", :applies),
            dep("q", "p"),
            dep("project:x", "a", :uses),
            dep("a", "project:y")
          ])

          link = fn from, to, count ->
            {from_area, from_tag, from_visibility} = from
            {to_area, to_tag, to_visibility} = to

            %{
              from_area: from_area,
              from_tag: from_tag,
              from_visibility: from_visibility,
              to_area: to_area,
              to_tag: to_tag,
              to_visibility: to_visibility,
              count: count
            }
          end

          open = fn area, tag -> {area, tag, "internal"} end
          partner = {"regulations", "walls", "role:partner"}

          assert a.d.graph.group_link_counts(a.d.scope, ["regulations"], :tag) == [
                   link.(open.("building", nil), open.("regulations", "roof"), 1),
                   link.(open.("building", nil), open.("regulations", "walls"), 1),
                   link.(open.("regulations", nil), partner, 1),
                   link.(open.("regulations", "roof"), open.("projects", nil), 1),
                   link.(open.("regulations", "walls"), open.("regulations", "roof"), 1),
                   link.(partner, open.("regulations", "roof"), 2)
                 ]

          # by area, the links within an area are nobody's line
          assert a.d.graph.group_link_counts(a.d.scope, ["regulations"], :area) == [
                   link.(open.("building", nil), open.("regulations", nil), 1),
                   link.(open.("regulations", nil), open.("projects", nil), 1)
                 ]

          # a link between two of the areas is counted once
          both = ["regulations", "projects"]

          for by <- [:tag, :area] do
            rows = a.d.graph.group_link_counts(a.d.scope, both, by)

            between =
              Enum.filter(rows, &({&1.from_area, &1.to_area} == {"regulations", "projects"}))

            assert Enum.sum_by(between, & &1.count) == 1
          end

          assert a.d.graph.group_link_counts(a.d.scope, [], :area) == []
        end
      end
    end
  end
end
