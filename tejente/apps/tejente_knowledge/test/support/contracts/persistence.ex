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
