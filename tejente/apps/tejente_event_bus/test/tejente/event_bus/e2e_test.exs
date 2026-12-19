defmodule Tejente.EventBus.E2ETest do
  @moduledoc """
  Runs WITHOUT the SQL sandbox: LISTEN/NOTIFY and SKIP LOCKED need real
  commits and several connections. `mix test --include outbox_e2e`.
  """
  use ExUnit.Case, async: false

  alias Tejente.EventBus.Delivery
  alias Tejente.EventBus.Test.{Outbox, SomethingHappened}
  alias Tejente.EventBus.TestRepo

  @moduletag :outbox_e2e

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(TestRepo, :auto)
    clean()
    Application.put_env(:tejente_event_bus, :test_pid, self())

    on_exit(fn ->
      Application.delete_env(:tejente_event_bus, :test_pid)
      clean()
      Ecto.Adapters.SQL.Sandbox.mode(TestRepo, :manual)
    end)
  end

  defp clean, do: TestRepo.query!("TRUNCATE event_bus_test.domain_events CASCADE")

  test "consumers are woken by NOTIFY on commit" do
    Application.put_env(:tejente_event_bus, :start_consumers, true)
    on_exit(fn -> Application.put_env(:tejente_event_bus, :start_consumers, false) end)
    start_supervised!(Outbox)
    # let the consumers do their first (empty) pass and arm the long poll timer
    Process.sleep(200)

    event = %SomethingHappened{id: Ecto.UUID.generate(), value: 7}
    {:ok, :ok} = TestRepo.transaction(fn -> Outbox.publish([event]) end)

    # poll_interval_ms is 60s in test config: only NOTIFY can deliver this quickly
    assert_receive {:handled, "test.recording", ^event}, 2_000
  end

  test "concurrent consumers never process the same delivery" do
    events = for i <- 1..40, do: %SomethingHappened{id: Ecto.UUID.generate(), value: i}
    {:ok, :ok} = TestRepo.transaction(fn -> Outbox.publish(events) end)

    config = %{Outbox.config() | batch_size: 5}

    1..4
    |> Enum.map(fn _ ->
      Task.async(fn ->
        Delivery.drain_subscriber(config, Tejente.EventBus.Test.RecordingSubscriber)
      end)
    end)
    |> Enum.map(&Task.await(&1, 10_000))

    handled = collect([])
    assert length(handled) == 40
    assert handled |> Enum.uniq() |> length() == 40
  end

  defp collect(acc) do
    receive do
      {:handled, "test.recording", event} -> collect([event | acc])
    after
      200 -> acc
    end
  end
end
