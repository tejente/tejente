defmodule Tejente.EventBus.Admin do
  @moduledoc "Read-side and operations for the outboxes listed in `config :tejente_event_bus, outboxes: [...]`."
  alias Tejente.EventBus.Config

  @spec outboxes() :: [module()]
  def outboxes, do: Application.get_env(:tejente_event_bus, :outboxes, [])

  @doc "Per-subscriber counts by status."
  @spec stats(module()) :: [map()]
  def stats(outbox) do
    %{repo: repo, prefix: p} = outbox.config()

    %{rows: rows} =
      repo.query!("""
      SELECT subscriber,
             count(*) FILTER (WHERE status = 'pending'),
             count(*) FILTER (WHERE status = 'processing'),
             count(*) FILTER (WHERE status = 'done'),
             count(*) FILTER (WHERE status = 'dead'),
             count(*) FILTER (WHERE status = 'discarded')
        FROM #{p}.event_deliveries
       GROUP BY subscriber
       ORDER BY subscriber
      """)

    for [subscriber, pending, processing, done, dead, discarded] <- rows do
      %{
        subscriber: subscriber,
        pending: pending,
        processing: processing,
        done: done,
        dead: dead,
        discarded: discarded
      }
    end
  end

  @doc "Most recent dead deliveries."
  @spec dead(module(), pos_integer()) :: [map()]
  def dead(outbox, limit \\ 50) do
    %{repo: repo, prefix: p} = outbox.config()

    %{rows: rows} =
      repo.query!(
        """
        SELECT d.id, d.subscriber, e.name, e.aggregate_id, d.attempts, d.last_error, d.updated_at
          FROM #{p}.event_deliveries d JOIN #{p}.domain_events e ON e.id = d.event_id
         WHERE d.status = 'dead'
         ORDER BY d.updated_at DESC
         LIMIT $1
        """,
        [limit]
      )

    for [id, subscriber, name, aggregate_id, attempts, error, at] <- rows do
      %{
        id: id,
        subscriber: subscriber,
        event: name,
        aggregate_id: aggregate_id,
        attempts: attempts,
        last_error: error,
        at: at
      }
    end
  end

  @doc "Moves a dead (or pending) delivery back to pending, due now, and wakes consumers."
  @spec retry(module(), integer()) :: :ok | {:error, :not_found}
  def retry(outbox, delivery_id) do
    config = %{repo: repo, prefix: p} = outbox.config()

    %{num_rows: n} =
      repo.query!(
        """
        UPDATE #{p}.event_deliveries
           SET status = 'pending', next_attempt_at = clock_timestamp(), locked_until = NULL, updated_at = clock_timestamp()
         WHERE id = $1 AND status IN ('dead', 'pending')
        """,
        [delivery_id]
      )

    if n == 1 do
      repo.query!("SELECT pg_notify($1, $2)", [Config.channel(config), p])
      :ok
    else
      {:error, :not_found}
    end
  end

  @doc "BUS2: moves every dead delivery of `subscriber` back to pending. Returns `{:ok, count}`."
  @spec retry_all(module(), String.t()) :: {:ok, non_neg_integer()}
  def retry_all(outbox, subscriber) do
    config = %{repo: repo, prefix: p} = outbox.config()

    %{num_rows: n} =
      repo.query!(
        """
        UPDATE #{p}.event_deliveries
           SET status = 'pending', next_attempt_at = clock_timestamp(), locked_until = NULL, updated_at = clock_timestamp()
         WHERE subscriber = $1 AND status = 'dead'
        """,
        [subscriber]
      )

    if n > 0,
      do: repo.query!("SELECT pg_notify($1, $2)", [Config.channel(config), p])

    {:ok, n}
  end

  @doc """
  BUS2: an operator decides not to retry a dead delivery. It becomes `discarded`
  (kept for audit, pruned like `done` after `prune_after_s`).
  """
  @spec discard(module(), integer()) :: :ok | {:error, :not_found}
  def discard(outbox, delivery_id) do
    %{repo: repo, prefix: p} = outbox.config()

    %{num_rows: n} =
      repo.query!(
        """
        UPDATE #{p}.event_deliveries
           SET status = 'discarded', processed_at = clock_timestamp(), updated_at = clock_timestamp()
         WHERE id = $1 AND status = 'dead'
        """,
        [delivery_id]
      )

    if n == 1, do: :ok, else: {:error, :not_found}
  end

  @doc """
  BUS3: per subscriber of the outbox (every configured one, idle ones included):
  pending deliveries, age in ms of the oldest pending or processing event (`nil`
  when none) and dead deliveries.
  """
  @spec lag(module()) :: [map()]
  def lag(outbox) do
    config = %{repo: repo, prefix: p} = outbox.config()

    %{rows: rows} =
      repo.query!("""
      SELECT d.subscriber,
             count(*) FILTER (WHERE d.status = 'pending'),
             (EXTRACT(EPOCH FROM clock_timestamp()
                - min(e.occurred_on) FILTER (WHERE d.status IN ('pending', 'processing'))) * 1000)::bigint,
             count(*) FILTER (WHERE d.status = 'dead')
        FROM #{p}.event_deliveries d JOIN #{p}.domain_events e ON e.id = d.event_id
       WHERE d.status IN ('pending', 'processing', 'dead')
       GROUP BY d.subscriber
      """)

    busy =
      Map.new(rows, fn [subscriber, pending, age, dead] ->
        {subscriber,
         %{subscriber: subscriber, pending: pending, oldest_pending_age_ms: age, dead: dead}}
      end)

    idle =
      config
      |> Config.available_subscribers()
      |> Map.new(
        &{&1.name(), %{subscriber: &1.name(), pending: 0, oldest_pending_age_ms: nil, dead: 0}}
      )

    idle |> Map.merge(busy) |> Map.values() |> Enum.sort_by(& &1.subscriber)
  end

  @doc """
  The database of every context: `:unreachable` when a table of an outbox cannot be read, else
  `:pending_migrations` when a context has a migration that was not run.
  """
  @spec database() :: :ok | :unreachable | :pending_migrations
  def database do
    cond do
      Enum.any?(outboxes(), &(health(&1) != :ok)) -> :unreachable
      Enum.any?(outboxes(), &pending_migrations?(&1.config().repo)) -> :pending_migrations
      true -> :ok
    end
  end

  defp pending_migrations?(repo),
    do: Enum.any?(Ecto.Migrator.migrations(repo), &match?({:down, _, _}, &1))

  @doc "Checks that the outbox tables are reachable."
  @spec health(module()) :: :ok | {:error, term()}
  def health(outbox) do
    %{repo: repo, prefix: p} = outbox.config()

    case repo.query("SELECT 1 FROM #{p}.domain_events LIMIT 1") do
      {:ok, _} -> :ok
      {:error, error} -> {:error, error}
    end
  end
end
