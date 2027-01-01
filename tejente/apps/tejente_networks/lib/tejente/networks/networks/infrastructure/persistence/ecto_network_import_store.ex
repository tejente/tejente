defmodule Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkImportStore do
  @moduledoc "Ecto adapter of `NetworkImportStore`."
  @behaviour Tejente.Networks.Networks.Domain.NetworkImportStore

  import Ecto.Query, only: [from: 2]

  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias Tejente.Networks.Networks.Infrastructure.Persistence.NetworkImportSchema, as: Schema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @impl true
  def insert(%NetworkImport{} = job) do
    now = DateTime.utc_now()

    row =
      job |> Schema.to_row() |> Map.merge(%{inserted_at: job.inserted_at || now, updated_at: now})

    case Repo.insert_all(Schema, [row], on_conflict: :nothing) do
      {1, _} -> :ok
      {0, _} -> {:error, :duplicate}
    end
  end

  @impl true
  def get(id), do: Schema |> Repo.get(id) |> to_domain()

  @impl true
  def by_request(request_id), do: Schema |> Repo.get_by(request_id: request_id) |> to_domain()

  @impl true
  def lock(id),
    do: from(i in Schema, where: i.id == ^id, lock: "FOR UPDATE") |> Repo.one() |> to_domain()

  @impl true
  def update(%NetworkImport{id: id} = job) do
    set =
      job
      |> NetworkImport.shed()
      |> Schema.to_row()
      |> Map.delete(:id)
      |> Map.put(:updated_at, DateTime.utc_now())

    # it may carry the sealed key of a protected file
    Repo.update_all(from(i in Schema, where: i.id == ^id), [set: Map.to_list(set)], log: false)
    :ok
  end

  @impl true
  def list do
    from(i in Schema, order_by: [desc: i.inserted_at])
    |> Repo.all()
    |> Enum.map(&Schema.to_domain/1)
  end

  @impl true
  def claim(holder, now, seconds) do
    abandoned = DateTime.add(now, -NetworkImport.abandoned_seconds())

    {:ok, job} =
      Repo.transaction(fn ->
        from(i in Schema,
          where:
            (is_nil(i.lease_until) or i.lease_until <= ^now) and
              (i.state in ["queued", "running", "activated"] or
                 (i.state in ["done", "failed", "cancelled"] and not i.upload_removed) or
                 (i.state == "uploading" and i.updated_at <= ^abandoned)),
          order_by: i.inserted_at,
          limit: 1,
          lock: "FOR UPDATE SKIP LOCKED"
        )
        |> Repo.one()
        |> case do
          nil ->
            nil

          row ->
            job = %{
              Schema.to_domain(row)
              | holder: holder,
                epoch: row.epoch + 1,
                lease_until: DateTime.add(now, seconds)
            }

            :ok = update(job)
            job
        end
      end)

    job
  end

  defp to_domain(nil), do: nil
  defp to_domain(row), do: Schema.to_domain(row)
end
