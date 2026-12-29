defmodule Tejente.Knowledge.ExternalSystems.Infrastructure.EctoDeliveryStore do
  @moduledoc """
  The notices to external systems (ADR-142): `knowledge.external_deliveries`, the queue and the log, and the
  last number of each case in `knowledge.external_delivery_numbers`. What a version tells is read from
  `knowledge.workflow_versions.notifies`.
  """
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.DeliveryStore

  alias Tejente.Knowledge.ExternalSystems.Domain.Delivery
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Repo, Sql}

  require Logger

  @columns ~w(id system_id case_id area event_id event stream number state attempts result status
              queued_at expires_at next_attempt_at lease_until tried_at finished_at)a
  @select Enum.join(@columns, ", ")

  # the atoms of the stored names, which the domain holds
  @states [:waiting, :delivered, :dropped]

  # the columns that change once queued, in the order `values/1` gives them
  @set "state = $3, attempts = $4, result = $5, status = $6, expires_at = $7, " <>
         "next_attempt_at = $8, lease_until = $9, tried_at = $10, finished_at = $11"

  @impl true
  def notifying(tx, {:version, version_id, case_id, area}) do
    one(
      "SELECT notifies FROM knowledge.workflow_versions " <>
        "WHERE network_id = $1 AND id = $2 AND notifies IS NOT NULL",
      [Sql.network(tx), version_id],
      fn [notifies] -> %{case_id: case_id, area: area, notifies: Codec.decode(notifies)} end
    )
  end

  def notifying(tx, {:case, id}) do
    one(
      """
      SELECT c.id, c.area, v.notifies FROM knowledge.cases c
      JOIN knowledge.workflow_versions v
        ON v.network_id = c.network_id AND v.id = c.data->'f'->>'version_id'
      WHERE c.network_id = $1 AND c.id = $2 AND v.notifies IS NOT NULL
      """,
      [Sql.network(tx), id],
      fn [case_id, area, notifies] ->
        %{case_id: case_id, area: area, notifies: Codec.decode(notifies)}
      end
    )
  end

  def notifying(tx, {:work, id}) do
    one(
      """
      SELECT c.id, c.area, v.notifies, w.phase FROM knowledge.work_items w
      JOIN knowledge.cases c ON c.network_id = w.network_id AND c.id = w.case_id
      JOIN knowledge.workflow_versions v
        ON v.network_id = c.network_id AND v.id = c.data->'f'->>'version_id'
      WHERE w.network_id = $1 AND w.id = $2 AND v.notifies IS NOT NULL
      """,
      [Sql.network(tx), id],
      fn [case_id, area, notifies, phase] ->
        %{case_id: case_id, area: area, notifies: Codec.decode(notifies), phase: phase}
      end
    )
  end

  defp one(sql, params, shape) do
    case Sql.rows(sql, params) do
      [row] -> shape.(row)
      [] -> nil
    end
  end

  # A savepoint: an error of the queue, also one of the database, leaves the transaction of the case usable.
  @impl true
  def isolated(_tx, about, fun) do
    Repo.query!("SAVEPOINT external_notices")

    try do
      fun.()
      Repo.query!("RELEASE SAVEPOINT external_notices")
    rescue
      exception ->
        Repo.query!("ROLLBACK TO SAVEPOINT external_notices")
        # only the kind and the ids: a message may quote what was being written
        Logger.warning("external notices not queued: #{inspect(exception.__struct__)} (#{about})")
    end

    :ok
  end

  @impl true
  def next_number(tx, case_id) do
    [[n]] =
      Sql.rows(
        """
        INSERT INTO knowledge.external_delivery_numbers AS numbers (network_id, case_id, n)
        VALUES ($1, $2, 1)
        ON CONFLICT (network_id, case_id) DO UPDATE SET n = numbers.n + 1
        RETURNING n
        """,
        [Sql.network(tx), case_id]
      )

    n
  end

  @impl true
  def enqueue(tx, %Delivery{} = delivery) do
    Sql.run(
      """
      INSERT INTO knowledge.external_deliveries
        (network_id, id, system_id, case_id, area, event_id, event, stream, number,
         queued_at, expires_at, next_attempt_at)
      SELECT $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12
      WHERE EXISTS (SELECT 1 FROM knowledge.external_systems
                    WHERE network_id = $1 AND id = $3 AND NOT disabled
                      AND confirmed_sealed IS NOT NULL)
      ON CONFLICT (network_id, system_id, event_id) DO NOTHING
      """,
      [
        Sql.network(tx),
        delivery.id,
        delivery.system_id,
        delivery.case_id,
        delivery.area,
        delivery.event_id,
        delivery.event,
        delivery.stream,
        delivery.number,
        delivery.queued_at,
        delivery.expires_at,
        delivery.next_attempt_at
      ]
    )

    :ok
  end

  @impl true
  def get(reader, id) do
    case load(
           "SELECT #{@select} FROM knowledge.external_deliveries " <>
             "WHERE network_id = $1 AND id = $2" <> Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [found] -> found
      [] -> nil
    end
  end

  @impl true
  def due(reader, now) do
    for [system_id] <-
          Sql.rows(
            """
            SELECT system_id FROM knowledge.external_deliveries
            WHERE network_id = $1 AND state = 'waiting' AND next_attempt_at <= $2
              AND (lease_until IS NULL OR lease_until <= $2)
            GROUP BY system_id ORDER BY min(next_attempt_at), system_id
            """,
            [Sql.network(reader), now]
          ),
        do: system_id
  end

  @impl true
  def claim(tx, system_id, now, lease_until) do
    case load(
           """
           UPDATE knowledge.external_deliveries
           SET lease_until = $4, attempts = attempts + 1, tried_at = $3
           WHERE network_id = $1 AND id = (
             SELECT id FROM knowledge.external_deliveries
             WHERE network_id = $1 AND system_id = $2 AND state = 'waiting'
               AND next_attempt_at <= $3 AND (lease_until IS NULL OR lease_until <= $3)
             ORDER BY attempts > 0, next_attempt_at, seq LIMIT 1
             FOR UPDATE SKIP LOCKED)
           RETURNING #{@select}
           """,
           [Sql.network(tx), system_id, now, lease_until]
         ) do
      [claimed] -> claimed
      [] -> nil
    end
  end

  @impl true
  def finish(tx, %Delivery{state: :delivered} = delivery), do: save(tx, delivery)

  def finish(tx, %Delivery{} = delivery) do
    Sql.run(
      "UPDATE knowledge.external_deliveries SET #{@set} " <>
        "WHERE network_id = $1 AND id = $2 AND state = 'waiting' AND attempts = $4",
      values(tx, delivery)
    )

    :ok
  end

  @impl true
  def save(tx, %Delivery{} = delivery) do
    Sql.run(
      "UPDATE knowledge.external_deliveries SET #{@set} WHERE network_id = $1 AND id = $2",
      values(tx, delivery)
    )

    :ok
  end

  defp values(tx, d),
    do: [
      Sql.network(tx),
      d.id,
      Atom.to_string(d.state),
      d.attempts,
      d.result && Atom.to_string(d.result),
      d.status,
      d.expires_at,
      d.next_attempt_at,
      d.lease_until,
      d.tried_at,
      d.finished_at
    ]

  @impl true
  def hurry(tx, system_id, now) do
    Sql.run(
      """
      UPDATE knowledge.external_deliveries SET next_attempt_at = $3
      WHERE network_id = $1 AND system_id = $2 AND state = 'waiting' AND next_attempt_at > $3
        AND (result = 'unreachable' OR (result = 'http' AND (status >= 500 OR status = ANY($4::int[]))))
      """,
      [Sql.network(tx), system_id, now, Delivery.not_now()]
    )

    :ok
  end

  @impl true
  def drop_waiting(tx, system_id, keep_areas, result, now) do
    Sql.run(
      """
      UPDATE knowledge.external_deliveries
      SET state = 'dropped', result = $3, finished_at = $4, lease_until = NULL
      WHERE network_id = $1 AND system_id = $2 AND state = 'waiting' AND area <> ALL($5::text[])
      """,
      [
        Sql.network(tx),
        system_id,
        Atom.to_string(result),
        now,
        if(keep_areas == :none, do: [], else: keep_areas)
      ]
    )

    :ok
  end

  @impl true
  def expire(tx, now) do
    Sql.run(
      """
      UPDATE knowledge.external_deliveries
      SET state = 'dropped', result = 'expired', finished_at = $2, lease_until = NULL
      WHERE network_id = $1 AND state = 'waiting' AND expires_at <= $2
        AND (lease_until IS NULL OR lease_until <= $2)
      """,
      [Sql.network(tx), now]
    )

    :ok
  end

  @impl true
  def purge(tx, before) do
    Sql.run(
      "DELETE FROM knowledge.external_deliveries " <>
        "WHERE network_id = $1 AND state <> 'waiting' AND queued_at < $2",
      [Sql.network(tx), before]
    )

    :ok
  end

  @impl true
  def failing(reader) do
    failures = Enum.map(Delivery.failures(), &Atom.to_string/1)

    for [system_id] <-
          Sql.rows(
            """
            SELECT system_id FROM (
              SELECT DISTINCT ON (system_id) system_id, result
              FROM knowledge.external_deliveries
              WHERE network_id = $1 AND tried_at IS NOT NULL AND result IS NOT NULL
              ORDER BY system_id, tried_at DESC, seq DESC
            ) latest
            WHERE result = ANY($2::text[])
            """,
            [Sql.network(reader), failures]
          ),
        do: system_id
  end

  @impl true
  def recent(reader, system_id, limit) do
    load(
      "SELECT #{@select} FROM knowledge.external_deliveries " <>
        "WHERE network_id = $1 AND system_id = $2 ORDER BY seq DESC LIMIT $3",
      [Sql.network(reader), system_id, limit]
    )
  end

  defp load(sql, params), do: sql |> Sql.rows(params) |> Enum.map(&delivery/1)

  defp delivery(row) do
    fields = Map.new(Enum.zip(@columns, row))

    struct!(Delivery, %{
      fields
      | state: known(@states, fields.state),
        result: fields.result && known(Delivery.results(), fields.result)
    })
  end

  defp known(known, text), do: Enum.find(known, &(Atom.to_string(&1) == text))
end
