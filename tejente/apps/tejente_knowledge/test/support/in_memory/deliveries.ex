defmodule Tejente.Knowledge.Test.InMemory.DeliveryStore do
  @moduledoc "The notices to external systems in memory."
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.DeliveryStore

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
  def recent(reader, system_id, limit),
    do: reader |> all() |> Enum.filter(&(&1.system_id == system_id)) |> Enum.reverse() |> Enum.take(limit)

  defp all(reader), do: OMap.values(Env.db(reader).external_deliveries)
end
