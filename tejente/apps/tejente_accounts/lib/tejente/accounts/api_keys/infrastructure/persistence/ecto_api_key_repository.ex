defmodule Tejente.Accounts.ApiKeys.Infrastructure.Persistence.EctoApiKeyRepository do
  @moduledoc "Ecto adapter of `ApiKeyRepository`."
  @behaviour Tejente.Accounts.ApiKeys.Domain.ApiKeyRepository
  import Ecto.Query

  alias Tejente.Accounts.ApiKeys.Infrastructure.Persistence.ApiKeySchema
  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @impl true
  def save(key) do
    key
    |> ApiKeySchema.from_domain()
    |> Repo.insert(
      on_conflict:
        {:replace,
         [:name, :permissions, :expires_at, :revoked_at, :available_for_handoffs, :updated_at]},
      conflict_target: :id
    )
    |> case do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def search(id), do: Repo.get(ApiKeySchema, id.value) |> to_domain()

  @impl true
  def search_by_prefix(prefix), do: Repo.get_by(ApiKeySchema, prefix: prefix) |> to_domain()

  @impl true
  def list_by_owner(owner_id, network) do
    query = from k in ApiKeySchema, where: k.owner_id == ^owner_id.value
    query = if network, do: where(query, [k], k.network_id == ^network), else: query

    Repo.all(query)
    |> Enum.map(&ApiKeySchema.to_domain/1)
  end

  @impl true
  def list_by_network(network) do
    from(k in ApiKeySchema, where: k.network_id == ^network, order_by: [desc: k.inserted_at])
    |> Repo.all()
    |> Enum.map(&ApiKeySchema.to_domain/1)
  end

  @impl true
  def list_available(network, owner_ids) do
    ids = Enum.map(owner_ids, & &1.value)

    from(k in ApiKeySchema,
      where: k.network_id == ^network and k.owner_id in ^ids and k.available_for_handoffs,
      order_by: k.name
    )
    |> Repo.all()
    |> Enum.map(&ApiKeySchema.to_domain/1)
  end

  @impl true
  def touch(id, at) do
    Repo.update_all(from(k in ApiKeySchema, where: k.id == ^id.value), set: [last_used_at: at])
    :ok
  end

  defp to_domain(nil), do: nil
  defp to_domain(row), do: ApiKeySchema.to_domain(row)
end
