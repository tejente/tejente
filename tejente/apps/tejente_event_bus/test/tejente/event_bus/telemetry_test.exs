defmodule Tejente.EventBus.TelemetryTest do
  # not async: swaps the global :outboxes and :lag_metrics config
  use Tejente.EventBus.Test.DataCase, async: false

  setup do
    previous =
      Map.new([:outboxes, :lag_metrics], &{&1, Application.get_env(:tejente_event_bus, &1)})

    Application.put_env(:tejente_event_bus, :outboxes, [Outbox])
    Application.put_env(:tejente_event_bus, :lag_metrics, true)

    on_exit(fn ->
      Enum.each(previous, fn {key, value} ->
        Application.put_env(:tejente_event_bus, key, value)
      end)
    end)
  end

  test "BUS3 dispatch_lag/0 emits one measurement per subscriber" do
    ref = :telemetry_test.attach_event_handlers(self(), [[:event_bus, :outbox, :lag]])
    publish([%SomethingHappened{id: uuid(), value: 1}])

    assert :ok = Tejente.EventBus.Telemetry.dispatch_lag()

    assert_received {[:event_bus, :outbox, :lag], ^ref, %{pending: 1, dead: 0},
                     %{subscriber: "test.recording", outbox: "Tejente.EventBus.Test.Outbox"}}
  end

  test "dispatch_lag/0 does nothing when disabled" do
    Application.put_env(:tejente_event_bus, :lag_metrics, false)
    ref = :telemetry_test.attach_event_handlers(self(), [[:event_bus, :outbox, :lag]])

    assert :ok = Tejente.EventBus.Telemetry.dispatch_lag()
    refute_received {[:event_bus, :outbox, :lag], ^ref, _, _}
  end
end
