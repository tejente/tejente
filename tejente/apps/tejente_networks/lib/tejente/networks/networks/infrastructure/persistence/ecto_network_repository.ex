defmodule Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository do
  @moduledoc "Ecto adapter of `NetworkRepository`."
  @behaviour Tejente.Networks.Networks.Domain.NetworkRepository

  alias Tejente.Networks.Networks.Infrastructure.Persistence.NetworkSchema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @impl true
  def save(network) do
    network
    |> NetworkSchema.changeset()
    |> Repo.insert(on_conflict: {:replace, [:name, :status, :updated_at]}, conflict_target: :id)
    |> case do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def end_onboarding(id, at) do
    import Ecto.Query, only: [from: 2]

    from(n in NetworkSchema, where: n.id == ^id.value and is_nil(n.onboarding_ended_at))
    |> Repo.update_all(set: [onboarding_ended_at: at, updated_at: at])

    :ok
  end

  @impl true
  def require_ai_key(id, required) do
    import Ecto.Query, only: [from: 2]

    from(n in NetworkSchema, where: n.id == ^id.value)
    |> Repo.update_all(set: [own_ai_key_required: required, updated_at: DateTime.utc_now()])

    :ok
  end

  @impl true
  def search(id), do: NetworkSchema |> Repo.get(id.value) |> to_domain()

  @impl true
  def created_at(id) do
    import Ecto.Query, only: [from: 2]

    from(n in NetworkSchema, where: n.id == ^id.value, select: n.inserted_at) |> Repo.one()
  end

  @impl true
  def lock(id) do
    import Ecto.Query, only: [from: 2]

    from(n in NetworkSchema, where: n.id == ^id.value, lock: "FOR UPDATE")
    |> Repo.one()
    |> to_domain()
  end

  @impl true
  def list do
    import Ecto.Query, only: [from: 2]
    from(n in NetworkSchema, order_by: n.id) |> Repo.all() |> Enum.map(&NetworkSchema.to_domain/1)
  end

  defp to_domain(nil), do: nil
  defp to_domain(row), do: NetworkSchema.to_domain(row)
end
