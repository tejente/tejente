defmodule Tejente.Knowledge.Test.InMemory.DeliveryStore do
  @moduledoc "The notices to external systems in memory."
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.DeliveryStore

  alias Tejente.Knowledge.ExternalSystems.Domain.Delivery
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  require Logger

  @impl true
  def notifying(tx, {:version, version_id, case_id, area}) do
    case OMap.get(Env.db(tx).workflow_versions, version_id) do
      %{notifies: [_ | _] = notifies} -> %{case_id: case_id, area: area, notifies: notifies}
      _ -> nil
    end
  end

  def notifying(tx, {:case, id}) do
    case OMap.get(Env.db(tx).cases, id) do
      nil -> nil
      c -> notifying(tx, {:version, c.version_id, c.id, c.area})
    end
  end

  def notifying(tx, {:work, id}) do
    with %{case_id: case_id} = work when case_id != nil <- OMap.get(Env.db(tx).work, id),
         %{} = told <- notifying(tx, {:case, case_id}) do
      Map.put(told, :phase, work.phase)
    else
      _ -> nil
    end
  end

  @impl true
  def isolated(tx, about, fun) do
    snapshot = Env.db(tx)

    try do
      fun.()
    rescue
      exception ->
        Env.update_db(tx, fn _ -> snapshot end)
        Logger.warning("external notices not queued: #{inspect(exception.__struct__)} (#{about})")
    end

    :ok
  end

  @impl true
  def next_number(tx, case_id) do
    Env.get_and_update_db(tx, fn db ->
      n = Map.get(db.external_delivery_numbers, case_id, 0) + 1
      {n, %{db | external_delivery_numbers: Map.put(db.external_delivery_numbers, case_id, n)}}
    end)
  end

  @impl true
  def enqueue(tx, delivery) do
    Env.update_db(tx, fn db ->
      system = OMap.get(db.external_systems, delivery.system_id)

      same? =
        Enum.any?(
          OMap.values(db.external_deliveries),
          &(&1.system_id == delivery.system_id and &1.event_id == delivery.event_id)
        )

      if system == nil or system.disabled or system.confirmed == nil or same?,
        do: db,
        else: %{db | external_deliveries: OMap.put(db.external_deliveries, delivery.id, delivery)}
    end)
  end

  @impl true
  def get(reader, id), do: OMap.get(Env.db(reader).external_deliveries, id)

  @impl true
  def due(reader, now),
    do:
      reader
      |> all()
      |> Enum.filter(&due?(&1, now))
      |> Enum.sort_by(& &1.next_attempt_at, DateTime)
      |> Enum.map(& &1.system_id)
      |> Enum.uniq()

  defp due?(d, now),
    do: d.state == :waiting and DateTime.compare(d.next_attempt_at, now) != :gt and free?(d, now)

  defp free?(%{lease_until: nil}, _now), do: true
  defp free?(%{lease_until: until}, now), do: DateTime.compare(until, now) != :gt

  @impl true
  def claim(tx, system_id, now, lease_until) do
    Env.get_and_update_db(tx, fn db ->
      next =
        db.external_deliveries
        |> OMap.values()
        |> Enum.filter(&(&1.system_id == system_id and due?(&1, now)))
        |> Enum.sort_by(&{&1.attempts > 0, DateTime.to_unix(&1.next_attempt_at, :microsecond)})
        |> List.first()

      case next do
        nil ->
          {nil, db}

        found ->
          claimed = %{
            found
            | lease_until: lease_until,
              attempts: found.attempts + 1,
              tried_at: now
          }

          {claimed, put(db, claimed)}
      end
    end)
  end

  defp put(db, d), do: %{db | external_deliveries: OMap.put(db.external_deliveries, d.id, d)}

  @impl true
  def finish(tx, %Delivery{state: :delivered} = delivery), do: save(tx, delivery)

  def finish(tx, delivery) do
    Env.update_db(tx, fn db ->
      case OMap.get(db.external_deliveries, delivery.id) do
        %{state: :waiting, attempts: attempts} when attempts == delivery.attempts ->
          put(db, delivery)

        _ ->
          db
      end
    end)
  end

  @impl true
  def save(tx, delivery) do
    Env.update_db(tx, fn db ->
      if OMap.get(db.external_deliveries, delivery.id), do: put(db, delivery), else: db
    end)
  end

  @impl true
  def hurry(tx, system_id, now) do
    change(
      tx,
      &(&1.system_id == system_id and &1.state == :waiting and
          Delivery.down?(&1.result, &1.status) and
          DateTime.compare(&1.next_attempt_at, now) == :gt),
      &%{&1 | next_attempt_at: now}
    )
  end

  @impl true
  def drop_waiting(tx, system_id, keep_areas, result, now) do
    kept = if keep_areas == :none, do: [], else: keep_areas

    change(
      tx,
      &(&1.system_id == system_id and &1.state == :waiting and &1.area not in kept),
      &%{&1 | state: :dropped, result: result, finished_at: now, lease_until: nil}
    )
  end

  @impl true
  def expire(tx, now) do
    change(
      tx,
      &(&1.state == :waiting and DateTime.compare(&1.expires_at, now) != :gt and free?(&1, now)),
      &%{&1 | state: :dropped, result: :expired, finished_at: now, lease_until: nil}
    )
  end

  defp change(tx, which, how) do
    Env.update_db(tx, fn db ->
      db.external_deliveries
      |> OMap.values()
      |> Enum.filter(which)
      |> Enum.reduce(db, &put(&2, how.(&1)))
    end)
  end

  @impl true
  def purge(tx, before) do
    Env.update_db(tx, fn db ->
      kept =
        db.external_deliveries
        |> OMap.values()
        |> Enum.filter(&(&1.state != :waiting and DateTime.compare(&1.queued_at, before) == :lt))
        |> Enum.reduce(db.external_deliveries, &OMap.delete(&2, &1.id))

      %{db | external_deliveries: kept}
    end)
  end

  @impl true
  def failing(reader) do
    reader
    |> all()
    |> Enum.filter(&(&1.tried_at != nil and &1.result != nil))
    |> Enum.group_by(& &1.system_id)
    |> Enum.filter(fn {_, rows} ->
      Enum.max_by(rows, & &1.tried_at, DateTime).result in Delivery.failures()
    end)
    |> Enum.map(&elem(&1, 0))
  end

  @impl true
  def recent(reader, system_id, limit),
    do:
      reader
      |> all()
      |> Enum.filter(&(&1.system_id == system_id))
      |> Enum.reverse()
      |> Enum.take(limit)

  defp all(reader), do: OMap.values(Env.db(reader).external_deliveries)
end
