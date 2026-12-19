defmodule Tejente.EventBus.OutboxTest do
  use Tejente.EventBus.Test.DataCase, async: true
  @moduletag :capture_log

  alias Tejente.EventBus.{Admin, Delivery, Reaper}

  describe "publish/1" do
    test "requires a surrounding transaction (R5)" do
      assert {:error, :not_in_transaction} =
               Outbox.publish([%SomethingHappened{id: uuid(), value: 1}])
    end

    test "stores the event and one delivery per interested subscriber (fan-out)" do
      publish([%SomethingHappened{id: uuid(), value: 1}, %Nobody{id: uuid()}])

      assert count("domain_events") == 2

      assert [["test.failing", "pending", 0, nil], ["test.recording", "pending", 0, nil]] =
               deliveries()
    end

    test "a rollback leaves neither events nor deliveries (R5)" do
      TestRepo.transaction(fn ->
        :ok = Outbox.publish([%SomethingHappened{id: uuid(), value: 1}])
        TestRepo.rollback(:boom)
      end)

      assert count("domain_events") == 0
      assert count("event_deliveries") == 0
    end
  end

  describe "drain/2 (R6)" do
    test "delivers to every subscriber once; failures are retried later with backoff" do
      event = %SomethingHappened{id: uuid(), value: 42}
      publish([event])

      assert %{done: 1, failed: 1} = Tejente.EventBus.drain(Outbox)
      assert_received {:handled, "test.recording", ^event}

      assert [["test.failing", "pending", 1, ":nope"], ["test.recording", "done", 1, nil]] =
               deliveries()

      # nothing due: done is never redelivered, failing waits for its backoff
      assert %{done: 0, failed: 0} = Tejente.EventBus.drain(Outbox)
      refute_received {:handled, _, _}
    end

    test "becomes dead after max_attempts and can be retried manually" do
      publish([%SomethingHappened{id: uuid(), value: 1}])
      Tejente.EventBus.drain(Outbox, subscriber: "test.failing")

      for _ <- 2..3 do
        [%{}] = [] ++ due_now("test.failing")
        Tejente.EventBus.drain(Outbox, subscriber: "test.failing")
      end

      assert [%{subscriber: "test.failing", attempts: 3, last_error: ":nope", id: id}] =
               Admin.dead(Outbox)

      assert %{subscriber: "test.failing", dead: 1} =
               Enum.find(Admin.stats(Outbox), &(&1.subscriber == "test.failing"))

      assert :ok = Admin.retry(Outbox, id)
      assert [] = Admin.dead(Outbox)
      assert {:error, :not_found} = Admin.retry(Outbox, -1)
    end

    test "exceptions in a subscriber are captured as failures" do
      publish([%Boom{id: uuid()}])

      assert %{done: 0, failed: 1} = Tejente.EventBus.drain(Outbox)
      assert [["test.raising", "pending", 1, error]] = deliveries()
      assert error =~ "kaboom"
    end

    test "emits telemetry per delivery (R11)" do
      ref = :telemetry_test.attach_event_handlers(self(), [[:event_bus, :deliver, :stop]])
      publish([%SomethingHappened{id: uuid(), value: 1}])
      Tejente.EventBus.drain(Outbox, subscriber: "test.recording")

      assert_received {[:event_bus, :deliver, :stop], ^ref, %{duration: _},
                       %{
                         subscriber: "test.recording",
                         event: "test.something.happened.v1",
                         result: :ok
                       }}
    end
  end

  test "Reaper releases deliveries locked by a dead consumer" do
    publish([%SomethingHappened{id: uuid(), value: 1}])

    TestRepo.query!("""
    UPDATE event_bus_test.event_deliveries
       SET status = 'processing', locked_until = clock_timestamp() - interval '1 second'
    """)

    assert Reaper.release_expired(Outbox.config()) == 2
    assert Enum.all?(deliveries(), fn [_, status, _, _] -> status == "pending" end)
  end

  describe "retention (BUS1)" do
    setup do
      {:ok, config: %{Outbox.config() | retain_events_s: 3600, prune_batch: 10}}
    end

    test "deletes old events whose deliveries are all done or discarded", %{config: config} do
      old_done = uuid()
      old_discarded = uuid()
      recent_done = uuid()

      publish(
        for id <- [old_done, old_discarded, recent_done], do: %SomethingHappened{id: id, value: 1}
      )

      set_status(old_done, "done")
      set_status(old_discarded, "discarded")
      set_status(recent_done, "done")
      age([old_done, old_discarded], 7200)

      assert Reaper.prune_events(config) == 2
      assert aggregate_ids() == [recent_done]
      assert count("event_deliveries") == 2
    end

    test "keeps old events still pending, processing or dead for any subscriber", %{
      config: config
    } do
      ids = for _ <- 1..3, do: uuid()
      publish(for id <- ids, do: %SomethingHappened{id: id, value: 1})
      age(ids, 7200)

      for {id, status} <- Enum.zip(ids, ~w(pending processing dead)) do
        set_status(id, "done")
        set_status(id, status, "test.failing")
      end

      assert Reaper.prune_events(config) == 0
      assert length(aggregate_ids()) == 3
    end

    test "works in bounded batches and can be disabled", %{config: config} do
      ids = for _ <- 1..3, do: uuid()
      publish(for id <- ids, do: %Nobody{id: id})
      age(ids, 7200)

      assert Reaper.prune_events(%{config | retain_events_s: nil}) == 0
      assert Reaper.prune_events(%{config | prune_batch: 2}) == 2
      assert Reaper.prune_events(config) == 1
    end

    test "prunes old discarded deliveries like done ones" do
      id = uuid()
      publish([%SomethingHappened{id: id, value: 1}])
      set_status(id, "discarded")

      TestRepo.query!(
        "UPDATE event_bus_test.event_deliveries SET processed_at = clock_timestamp() - interval '2 hours'"
      )

      assert Reaper.prune(%{Outbox.config() | prune_after_s: 3600}) == 2
    end
  end

  describe "dead letters and lag (BUS2, BUS3)" do
    test "retry_all/2 revives every dead delivery of a subscriber" do
      ids = for _ <- 1..2, do: uuid()
      publish(for id <- ids, do: %SomethingHappened{id: id, value: 1})
      for id <- ids, do: set_status(id, "dead", "test.failing")

      assert {:ok, 2} = Admin.retry_all(Outbox, "test.failing")
      assert {:ok, 0} = Admin.retry_all(Outbox, "test.failing")
      assert Admin.dead(Outbox) == []
    end

    test "discard/2 drops a dead delivery and counts it apart" do
      publish([%SomethingHappened{id: uuid(), value: 1}])
      [%{id: delivery_id}] = mark_dead("test.failing")

      assert :ok = Admin.discard(Outbox, delivery_id)
      assert {:error, :not_found} = Admin.discard(Outbox, delivery_id)
      assert Admin.dead(Outbox) == []

      assert %{discarded: 1, dead: 0} =
               Enum.find(Admin.stats(Outbox), &(&1.subscriber == "test.failing"))
    end

    test "lag/1 lists every subscriber with pending, oldest pending age and dead" do
      id = uuid()
      publish([%SomethingHappened{id: id, value: 1}])
      age([id], 5)
      set_status(id, "dead", "test.failing")

      lag = Map.new(Admin.lag(Outbox), &{&1.subscriber, &1})

      assert %{pending: 1, dead: 0, oldest_pending_age_ms: age} = lag["test.recording"]
      assert age >= 5_000
      assert %{pending: 0, dead: 1, oldest_pending_age_ms: nil} = lag["test.failing"]
      assert %{pending: 0, dead: 0, oldest_pending_age_ms: nil} = lag["test.raising"]
    end
  end

  test "backoff grows exponentially and is capped" do
    config = %{Outbox.config() | backoff_base_ms: 1_000, backoff_max_ms: 10_000}

    assert Delivery.backoff_ms(config, 1) in 500..1_000
    assert Delivery.backoff_ms(config, 3) in 2_000..4_000
    assert Delivery.backoff_ms(config, 20) in 5_000..10_000
  end

  test "Config rejects duplicated subscriber names and invalid prefixes" do
    Application.put_env(:tejente_event_bus, :dup_outbox,
      subscribers: [
        Tejente.EventBus.Test.RecordingSubscriber,
        Tejente.EventBus.Test.RecordingSubscriber
      ]
    )

    assert_raise ArgumentError, ~r/duplicated subscriber names/, fn ->
      Tejente.EventBus.Config.build(:dup_outbox, :tejente_event_bus, TestRepo, "x")
    end

    assert_raise ArgumentError, ~r/invalid outbox prefix/, fn ->
      Tejente.EventBus.Config.build(:x, :tejente_event_bus, TestRepo, "x; DROP TABLE y")
    end
  end

  test "Admin.health/1" do
    assert :ok = Admin.health(Outbox)
  end

  defp set_status(aggregate_id, status, subscriber \\ nil) do
    TestRepo.query!(
      """
      UPDATE event_bus_test.event_deliveries d SET status = $2
        FROM event_bus_test.domain_events e
       WHERE e.id = d.event_id AND e.aggregate_id = $1 AND ($3::text IS NULL OR d.subscriber = $3)
      """,
      [aggregate_id, status, subscriber]
    )
  end

  defp age(aggregate_ids, seconds) do
    TestRepo.query!(
      "UPDATE event_bus_test.domain_events SET occurred_on = clock_timestamp() - make_interval(secs => $2) WHERE aggregate_id = ANY($1)",
      [aggregate_ids, seconds]
    )
  end

  defp aggregate_ids,
    do:
      TestRepo.query!("SELECT aggregate_id FROM event_bus_test.domain_events").rows
      |> List.flatten()

  defp mark_dead(subscriber) do
    TestRepo.query!(
      "UPDATE event_bus_test.event_deliveries SET status = 'dead' WHERE subscriber = $1 RETURNING id",
      [subscriber]
    ).rows
    |> Enum.map(fn [id] -> %{id: id} end)
  end

  defp due_now(subscriber) do
    TestRepo.query!(
      "UPDATE event_bus_test.event_deliveries SET next_attempt_at = clock_timestamp() WHERE subscriber = $1 RETURNING id",
      [subscriber]
    ).rows
    |> Enum.map(fn [_] -> %{} end)
  end
end
