defmodule Tejente.EventBus.Reaper do
  @moduledoc """
  Periodically releases deliveries stuck in `processing` past `locked_until`
  (crashed consumer or node), prunes old `done`/`discarded` deliveries and (BUS1)
  deletes events older than `retain_events_s` that nobody still needs.
  Emits `[:event_bus, :reaper, :pruned]` with `%{released, deliveries, events}`. A database error is logged and
  the next tick tries again.
  """
  use GenServer
  require Logger

  @interval 30_000

  def start_link(outbox),
    do: GenServer.start_link(__MODULE__, outbox, name: Module.concat(outbox, Reaper))

  @impl true
  def init(outbox) do
    send(self(), :tick)
    {:ok, outbox}
  end

  @impl true
  def handle_info(:tick, outbox) do
    sweep(outbox)
    Process.send_after(self(), :tick, @interval)
    {:noreply, outbox}
  end

  defp sweep(outbox) do
    config = outbox.config()

    :telemetry.execute(
      [:event_bus, :reaper, :pruned],
      %{
        released: release_expired(config),
        deliveries: prune(config),
        events: prune_events(config)
      },
      %{outbox: inspect(outbox)}
    )
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.error("event_bus reaper #{inspect(outbox)}: " <> Exception.message(error))
  end

  @doc "Returns the number of released deliveries."
  def release_expired(%{repo: repo, prefix: p}) do
    %{num_rows: n} =
      repo.query!("""
      UPDATE #{p}.event_deliveries
         SET status = 'pending', locked_until = NULL, next_attempt_at = clock_timestamp(), updated_at = clock_timestamp()
       WHERE status = 'processing' AND locked_until < clock_timestamp()
      """)

    n
  end

  def prune(%{repo: repo, prefix: p, prune_after_s: seconds}) do
    %{num_rows: n} =
      repo.query!(
        "DELETE FROM #{p}.event_deliveries WHERE status IN ('done', 'discarded') AND processed_at < clock_timestamp() - make_interval(secs => $1)",
        [seconds]
      )

    n
  end

  @doc """
  BUS1: deletes up to `prune_batch` events older than `retain_events_s` whose
  deliveries are all `done` or `discarded` (a `pending`, `processing` or `dead`
  delivery keeps the event). Their remaining deliveries go with them (cascade).
  Returns the number of deleted events.
  """
  def prune_events(%{retain_events_s: nil}), do: 0

  def prune_events(%{repo: repo, prefix: p, retain_events_s: seconds, prune_batch: batch}) do
    %{num_rows: n} =
      repo.query!(
        """
        DELETE FROM #{p}.domain_events
         WHERE id IN (
           SELECT e.id
             FROM #{p}.domain_events e
            WHERE e.occurred_on < clock_timestamp() - make_interval(secs => $1)
              AND NOT EXISTS (
                SELECT 1 FROM #{p}.event_deliveries d
                 WHERE d.event_id = e.id AND d.status IN ('pending', 'processing', 'dead'))
            ORDER BY e.occurred_on
            LIMIT $2)
        """,
        [seconds, batch]
      )

    n
  end
end
