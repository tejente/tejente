defmodule Tejente.EventBus.Delivery do
  @moduledoc """
  Claims and processes deliveries of one subscriber.

  Claiming marks rows as `processing` (committed immediately) with
  `FOR UPDATE SKIP LOCKED`, so several consumers/nodes never take the same row.
  A crashed consumer's rows are released by `Tejente.EventBus.Reaper` after
  `lock_timeout_s`.
  """
  require Logger

  alias Tejente.EventBus.Config

  @spec drain_subscriber(Config.t(), module()) :: %{
          done: non_neg_integer(),
          failed: non_neg_integer()
        }
  def drain_subscriber(config, subscriber, acc \\ %{done: 0, failed: 0}) do
    case process_batch(config, subscriber) do
      %{done: 0, failed: 0} ->
        acc

      result ->
        drain_subscriber(config, subscriber, %{
          done: acc.done + result.done,
          failed: acc.failed + result.failed
        })
    end
  end

  @spec process_batch(Config.t(), module()) :: %{
          done: non_neg_integer(),
          failed: non_neg_integer()
        }
  def process_batch(%Config{} = config, subscriber) do
    config
    |> claim(subscriber.name())
    |> Enum.reduce(%{done: 0, failed: 0}, fn row, acc ->
      case deliver(config, subscriber, row) do
        :done -> %{acc | done: acc.done + 1}
        :failed -> %{acc | failed: acc.failed + 1}
      end
    end)
  end

  defp claim(%Config{repo: repo, prefix: p} = config, subscriber_name) do
    sql = """
    UPDATE #{p}.event_deliveries d
       SET status = 'processing',
           attempts = d.attempts + 1,
           locked_until = clock_timestamp() + make_interval(secs => $3),
           updated_at = clock_timestamp()
      FROM (SELECT d2.id
              FROM #{p}.event_deliveries d2
              JOIN #{p}.domain_events e ON e.id = d2.event_id
             WHERE d2.subscriber = $1
               AND d2.status = 'pending'
               AND d2.next_attempt_at <= clock_timestamp()
             ORDER BY e.position
             LIMIT $2
               FOR UPDATE OF d2 SKIP LOCKED) due,
           #{p}.domain_events ev
     WHERE d.id = due.id AND ev.id = d.event_id
    RETURNING d.id, d.attempts, ev.id, ev.name, ev.aggregate_id, ev.payload, ev.occurred_on, ev.position
    """

    %{rows: rows} = repo.query!(sql, [subscriber_name, config.batch_size, config.lock_timeout_s])

    rows
    |> Enum.map(fn [id, attempts, event_id, name, aggregate_id, payload, occurred_on, position] ->
      %{
        id: id,
        attempts: attempts,
        event_id: Ecto.UUID.load!(event_id),
        name: name,
        aggregate_id: aggregate_id,
        payload: payload,
        occurred_on: occurred_on,
        position: position
      }
    end)
    |> Enum.sort_by(& &1.position)
  end

  defp deliver(config, subscriber, row) do
    metadata = %{
      outbox: config.outbox,
      subscriber: subscriber.name(),
      event: row.name,
      attempt: row.attempts
    }

    result =
      :telemetry.span([:event_bus, :deliver], metadata, fn ->
        result = handle(subscriber, row)
        {result, Map.put(metadata, :result, if(result == :ok, do: :ok, else: :error))}
      end)

    case result do
      :ok ->
        mark_done(config, row)
        :done

      {:error, reason} ->
        mark_failed(config, row, reason)
        :failed
    end
  end

  defp handle(subscriber, row) do
    with {:ok, module} <- event_module(subscriber, row.name),
         {:ok, event} <- module.from_map(row.payload) do
      case subscriber.handle(event) do
        :ok -> :ok
        {:ok, _} -> :ok
        {:error, reason} -> {:error, reason}
        other -> {:error, {:unexpected_return, other}}
      end
    end
  rescue
    exception -> {:error, Exception.format(:error, exception, __STACKTRACE__)}
  catch
    kind, reason -> {:error, Exception.format(kind, reason, __STACKTRACE__)}
  end

  defp event_module(subscriber, name) do
    case Enum.find(subscriber.subscribed_to(), &(&1.name() == name)) do
      nil -> {:error, {:unknown_event, name}}
      module -> {:ok, module}
    end
  end

  defp mark_done(%Config{repo: repo, prefix: p}, row) do
    repo.query!(
      """
      UPDATE #{p}.event_deliveries
         SET status = 'done', processed_at = clock_timestamp(), locked_until = NULL, last_error = NULL, updated_at = clock_timestamp()
       WHERE id = $1
      """,
      [row.id]
    )
  end

  defp mark_failed(%Config{repo: repo, prefix: p} = config, row, reason) do
    error = if is_binary(reason), do: reason, else: inspect(reason)

    Logger.warning(
      "event_bus: #{inspect(config.outbox)} #{row.name} attempt #{row.attempts} failed: #{error}"
    )

    if row.attempts >= config.max_attempts do
      repo.query!(
        """
        UPDATE #{p}.event_deliveries
           SET status = 'dead', locked_until = NULL, last_error = $2, updated_at = clock_timestamp()
         WHERE id = $1
        """,
        [row.id, error]
      )
    else
      repo.query!(
        """
        UPDATE #{p}.event_deliveries
           SET status = 'pending', locked_until = NULL, last_error = $2, updated_at = clock_timestamp(),
               next_attempt_at = clock_timestamp() + make_interval(secs => $3::float8 / 1000)
         WHERE id = $1
        """,
        [row.id, error, backoff_ms(config, row.attempts)]
      )
    end
  end

  @doc "Exponential backoff with full jitter, capped."
  def backoff_ms(%Config{backoff_base_ms: base, backoff_max_ms: max}, attempts) do
    ceiling = min(max, base * Integer.pow(2, max(attempts - 1, 0)))
    div(ceiling, 2) + :rand.uniform(max(div(ceiling, 2), 1))
  end
end
