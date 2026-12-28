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

      describe "OutboxStore by event" do
        test "DE31 gives the notices of the events asked for, delivered or not" do
          a = adapters()
          other = item("n3")
          other = %{other | event: %{other.event | id: "event_9"}}

          write(a, fn tx ->
            for notice <- [item("n1"), item("n2"), other],
                do: :ok = a.d.outbox.enqueue(tx, notice)
          end)

          :ok = a.d.outbox.mark_delivered(a.d.scope, ["n1"])
          assert ids(a.d.outbox.of_events(a.d.scope, ["event_1"])) == ["n1", "n2"]

          assert ids(a.d.outbox.of_events(a.d.scope, ["event_9", "event_1"])) == [
                   "n1",
                   "n2",
                   "n3"
                 ]

          assert a.d.outbox.of_events(a.d.scope, ["event_2"]) == []
          assert a.d.outbox.of_events(a.d.scope, []) == []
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

      describe "AreaGuideStore by claim" do
        test "DE25 removes only the examples of the area that name the claim" do
          a = adapters()
          example = &%{kind: :rejected, claim_text: &1, claim: &2}

          write(a, fn tx ->
            :ok = a.d.guides.add_example(tx, "regulations", example.("a", "claim_1"))
            :ok = a.d.guides.add_example(tx, "regulations", example.("a", "claim_2"))
            :ok = a.d.guides.add_example(tx, "regulations", %{kind: :rejected, claim_text: "a"})
            :ok = a.d.guides.add_example(tx, "projects", example.("a", "claim_1"))
          end)

          write(a, &(:ok = a.d.guides.remove_examples(&1, "regulations", "claim_1")))

          left = &Enum.map(a.d.guides.similar(a.d.scope, &1, "x", 10), fn e -> e[:claim] end)
          assert left.("regulations") == ["claim_2", nil]
          assert left.("projects") == ["claim_1"]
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
