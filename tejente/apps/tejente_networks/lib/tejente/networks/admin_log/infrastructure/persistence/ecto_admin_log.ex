defmodule Tejente.Networks.AdminLog.Infrastructure.Persistence.EctoAdminLog do
  @moduledoc "Ecto adapter of `AdminLogRepository`: `networks.admin_log`, append only."
  @behaviour Tejente.Networks.AdminLog.Domain.AdminLogRepository

  import Ecto.Query, only: [from: 2]

  alias Tejente.Networks.AdminLog.Infrastructure.Persistence.AdminLogSchema, as: Schema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @fields [:network_id, :id, :at, :by, :event, :on, :reason, :detail, :source_id]

  @impl true
  def record(entry) do
    # the only conflict possible is the one of `source_id`: an event delivered again
    case Repo.insert(struct!(Schema, entry), on_conflict: :nothing) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def get(network_id, id) do
    case Repo.get_by(Schema, network_id: network_id, id: id) do
      nil -> nil
      row -> Map.take(row, @fields)
    end
  end

  @impl true
  def list(network_id, filters) do
    from(e in matching(network_id, filters),
      order_by: [desc: e.at, desc: e.id],
      limit: ^filters.limit
    )
    |> older_than(filters[:before])
    |> Repo.all()
    |> Enum.map(&Map.take(&1, @fields))
  end

  @impl true
  def count(network_id, filters), do: Repo.aggregate(matching(network_id, filters), :count)

  defp matching(network_id, filters) do
    from(e in Schema, where: e.network_id == ^network_id)
    |> by_actor(filters[:actor_id])
    |> by_event(filters[:event])
    |> since(filters[:from])
    |> up_to(filters[:until])
  end

  defp by_actor(query, nil), do: query

  defp by_actor(query, actor),
    do: from(e in query, where: e.by == ^actor or e.on == ^actor)

  defp by_event(query, nil), do: query
  defp by_event(query, event), do: from(e in query, where: e.event == ^event)

  defp since(query, nil), do: query
  defp since(query, at), do: from(e in query, where: e.at >= ^usec(at))

  defp up_to(query, nil), do: query
  defp up_to(query, at), do: from(e in query, where: e.at <= ^usec(at))

  defp older_than(query, nil), do: query

  defp older_than(query, %{at: at, id: id}),
    do: from(e in query, where: e.at < ^at or (e.at == ^at and e.id < ^id))

  defp usec(%DateTime{microsecond: {usec, _}} = at), do: %{at | microsecond: {usec, 6}}
end
