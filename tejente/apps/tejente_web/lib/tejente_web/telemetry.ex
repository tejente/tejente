defmodule TejenteWeb.Telemetry do
  use Supervisor
  import Telemetry.Metrics

  def start_link(arg) do
    Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
  end

  @impl true
  def init(_arg) do
    children = [
      # Telemetry poller will execute the given period measurements
      # every 10_000ms. Learn more here: https://telemetry-metrics.hexdocs.pm
      {:telemetry_poller, measurements: periodic_measurements(), period: 10_000}
      # Add reporters as children of your supervision tree.
      # {Telemetry.Metrics.ConsoleReporter, metrics: metrics()}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  def metrics do
    [
      # Phoenix Metrics
      summary("phoenix.endpoint.start.system_time",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.endpoint.stop.duration",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.start.system_time",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.exception.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.stop.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.socket_connected.duration",
        unit: {:native, :millisecond}
      ),
      sum("phoenix.socket_drain.count"),
      summary("phoenix.channel_joined.duration",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.channel_handled_in.duration",
        tags: [:event],
        unit: {:native, :millisecond}
      ),

      # VM Metrics
      summary("vm.memory.total", unit: {:byte, :kilobyte}),
      summary("vm.total_run_queue_lengths.total"),
      summary("vm.total_run_queue_lengths.cpu"),
      summary("vm.total_run_queue_lengths.io"),

      # Event bus (R11, BUS3)
      summary("event_bus.deliver.stop.duration",
        tags: [:subscriber, :result],
        unit: {:native, :millisecond}
      ),
      last_value("event_bus.outbox.lag.pending", tags: [:outbox, :subscriber]),
      last_value("event_bus.outbox.lag.oldest_pending_age_ms",
        tags: [:outbox, :subscriber],
        unit: :millisecond
      ),
      last_value("event_bus.outbox.lag.dead", tags: [:outbox, :subscriber]),
      sum("event_bus.reaper.pruned.events", tags: [:outbox]),

      # The trays of `pending` (ADR-073): size, delay of the process, rebuilds and drift
      last_value("knowledge.pending.trays.trays", tags: [:network]),
      last_value("knowledge.pending.trays.waiting", tags: [:network]),
      last_value("knowledge.pending.trays.items", tags: [:network]),
      last_value("knowledge.pending.trays.lag_s", tags: [:network], unit: :second),
      summary("knowledge.pending.apply.lag_ms", tags: [:network], unit: :millisecond),
      counter("knowledge.pending.rebuild.items", tags: [:network, :reason]),
      sum("knowledge.pending.drift.missing", tags: [:network]),
      sum("knowledge.pending.drift.extra", tags: [:network])
    ]
  end

  defp periodic_measurements do
    [
      # A module, function and arguments to be invoked periodically.
      # This function must call :telemetry.execute/3 and a metric must be added above.
      # {TejenteWeb, :count_users, []}
      {Tejente.EventBus.Telemetry, :dispatch_lag, []},
      {TejenteWeb.PendingTrays, :measure, []}
    ]
  end
end
