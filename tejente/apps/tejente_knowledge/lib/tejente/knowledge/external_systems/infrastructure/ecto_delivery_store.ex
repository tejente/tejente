defmodule Tejente.Knowledge.ExternalSystems.Infrastructure.EctoDeliveryStore do
  @moduledoc """
  The notices to external systems (ADR-142): `knowledge.external_deliveries`, the queue and the log, and the
  last number of each case in `knowledge.external_delivery_numbers`. What a version tells is read from
  `knowledge.workflow_versions.notifies`.
  """
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.DeliveryStore

  alias Tejente.Knowledge.ExternalSystems.Domain.{Delivery, PhaseCode}
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Repo, Sql}

  require Logger

  @columns ~w(id system_id case_id area event_id event stream number state attempts result status
              queued_at expires_at next_attempt_at lease_until tried_at finished_at work_id visit generation
              first_delivered_at code_ended_at handed_off_at tell_after)a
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
         queued_at, expires_at, next_attempt_at, work_id, visit)
      SELECT $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14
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
        delivery.next_attempt_at,
        delivery.work_id,
        delivery.visit
      ]
    )

    :ok
  end

  @impl true
  def attach(tx, system_id, event_id, work_id, visit) do
    Sql.rows(
      """
      UPDATE knowledge.external_deliveries SET work_id = $4, visit = $5
      WHERE network_id = $1 AND system_id = $2 AND event_id = $3
      RETURNING id
      """,
      [Sql.network(tx), system_id, event_id, work_id, visit]
    ) != []
  end

  @impl true
  def end_codes(tx, {:work, work_id}, now) do
    # ended because the work left or its notice was replaced: nothing of it is told
    Sql.run(
      "UPDATE knowledge.external_deliveries " <>
        "SET code_ended_at = COALESCE(code_ended_at, $3), handed_off_at = COALESCE(handed_off_at, $3) " <>
        "WHERE network_id = $1 AND work_id = $2",
      [Sql.network(tx), work_id, now]
    )

    :ok
  end

  def end_codes(tx, {:system, system_id, keep_areas}, now) do
    Sql.run(
      "UPDATE knowledge.external_deliveries SET code_ended_at = $3 " <>
        "WHERE network_id = $1 AND system_id = $2 AND work_id IS NOT NULL AND code_ended_at IS NULL " <>
        "AND area <> ALL($4::text[])",
      [Sql.network(tx), system_id, now, if(keep_areas == :none, do: [], else: keep_areas)]
    )

    :ok
  end

  @impl true
  def requeue_unlinked(tx, now) do
    Sql.run(
      """
      UPDATE knowledge.external_deliveries
      SET state = 'waiting', attempts = 0, result = NULL, status = NULL, finished_at = NULL,
        lease_until = NULL, next_attempt_at = $2, expires_at = $3
      WHERE network_id = $1 AND state = 'delivered' AND work_id IS NOT NULL AND first_delivered_at IS NULL
      """,
      [Sql.network(tx), now, Delivery.expires_at(now)]
    )

    :ok
  end

  @impl true
  def of_work(reader, work_id) do
    case load(
           "SELECT #{@select} FROM knowledge.external_deliveries " <>
             "WHERE network_id = $1 AND work_id = $2 ORDER BY queued_at DESC, id DESC LIMIT 1" <>
             Sql.for_update(reader),
           [Sql.network(reader), work_id]
         ) do
      [delivery] -> delivery
      [] -> nil
    end
  end

  @impl true
  def unanswered(reader, now) do
    load(
      "SELECT #{@select} FROM knowledge.external_deliveries " <>
        "WHERE network_id = $1 AND work_id IS NOT NULL AND handed_off_at IS NULL " <>
        "AND (state = 'dropped' OR code_ended_at IS NOT NULL OR first_delivered_at <= $2) " <>
        "AND (tell_after IS NULL OR tell_after <= $3) " <>
        "ORDER BY tell_after NULLS FIRST, queued_at, id LIMIT 100",
      [Sql.network(reader), PhaseCode.delivered_before(now), now]
    )
  end

  @impl true
  def postpone(tx, delivery, until) do
    Sql.run(
      "UPDATE knowledge.external_deliveries SET tell_after = $3 " <>
        "WHERE network_id = $1 AND id = $2",
      [Sql.network(tx), delivery.id, until]
    )

    :ok
  end

  @impl true
  def handed_off(tx, delivery, now) do
    Sql.run(
      # a row queued and never sent again has no generation yet
      "UPDATE knowledge.external_deliveries SET handed_off_at = $4 " <>
        "WHERE network_id = $1 AND id = $2 AND COALESCE(generation, 0) = $3 AND handed_off_at IS NULL",
      [Sql.network(tx), delivery.id, delivery.generation, now]
    ) == 1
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
  # the end of a code and the telling of the owner are written by others meanwhile: not from here
  def finish(tx, %Delivery{state: :delivered} = delivery) do
    Sql.run(
      "UPDATE knowledge.external_deliveries " <>
        "SET #{@set}, first_delivered_at = COALESCE(first_delivered_at, $12) " <>
        "WHERE network_id = $1 AND id = $2",
      values(tx, delivery) ++ [delivery.first_delivered_at]
    )

    :ok
  end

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
      "UPDATE knowledge.external_deliveries SET #{@set}, generation = $12, first_delivered_at = $13, " <>
        "code_ended_at = $14, handed_off_at = $15, tell_after = $16 " <>
        "WHERE network_id = $1 AND id = $2",
      values(tx, delivery) ++
        [
          delivery.generation,
          delivery.first_delivered_at,
          delivery.code_ended_at,
          delivery.handed_off_at,
          delivery.tell_after
        ]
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
      # a phase notice goes by what asking again renews, and never before its owner was told or it was
      # found to need nothing, which is after its code ended
      "DELETE FROM knowledge.external_deliveries " <>
        "WHERE network_id = $1 AND state <> 'waiting' AND CASE WHEN work_id IS NULL " <>
        "THEN queued_at < $2 ELSE handed_off_at IS NOT NULL AND expires_at < $2 END",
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
        result: fields.result && known(Delivery.results(), fields.result),
        generation: fields.generation || 0
    })
  end

  defp known(known, text), do: Enum.find(known, &(Atom.to_string(&1) == text))
end
