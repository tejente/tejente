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
        result: fields.result && String.to_existing_atom(fields.result)
    })
  end

  defp known(known, text), do: Enum.find(known, &(Atom.to_string(&1) == text))
end
