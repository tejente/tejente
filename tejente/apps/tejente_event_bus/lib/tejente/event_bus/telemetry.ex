defmodule Tejente.EventBus.Telemetry do
  @moduledoc """
  Periodic measurements for `:telemetry_poller` (BUS3). Add to the web's poller:

      {:telemetry_poller, measurements: [{Tejente.EventBus.Telemetry, :dispatch_lag, []}], period: 10_000}

  Emits `[:event_bus, :outbox, :lag]` per subscriber with
  `%{pending, oldest_pending_age_ms, dead}` and metadata `%{outbox, subscriber}`
  (`oldest_pending_age_ms` is 0 when nothing is pending). Disabled with
  `config :tejente_event_bus, lag_metrics: false` (tests: the poller runs outside the SQL sandbox).
  """
  require Logger
  alias Tejente.EventBus.Admin

  def dispatch_lag do
    if Application.get_env(:tejente_event_bus, :lag_metrics, true), do: emit_lag()
    :ok
  end

  defp emit_lag do
    for outbox <- Admin.outboxes(), row <- lag(outbox) do
      :telemetry.execute(
        [:event_bus, :outbox, :lag],
        %{
          pending: row.pending,
          oldest_pending_age_ms: row.oldest_pending_age_ms || 0,
          dead: row.dead
        },
        %{outbox: inspect(outbox), subscriber: row.subscriber}
      )
    end
  end

  # The poller drops a measurement that raises: a database hiccup must not stop it.
  defp lag(outbox) do
    Admin.lag(outbox)
  rescue
    error ->
      Logger.warning("event_bus lag of #{inspect(outbox)} failed: #{Exception.message(error)}")
      []
  end
end
