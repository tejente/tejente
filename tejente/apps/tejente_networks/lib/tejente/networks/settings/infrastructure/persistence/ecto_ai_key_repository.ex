defmodule Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiKeyRepository do
  @moduledoc "Ecto adapter of `AiKeyRepository`: one row per network."
  @behaviour Tejente.Networks.Settings.Domain.AiKeyRepository

  import Ecto.Query, only: [from: 2]

  alias Tejente.Networks.Settings.Domain.AiKey
  alias Tejente.Networks.Settings.Infrastructure.Persistence.AiKeySchema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @fields [:network_id, :secret, :last4, :failed_at, :failure, :updated_at]

  @impl true
  def get(network_id) do
    with %AiKeySchema{} = row <- Repo.get(AiKeySchema, network_id),
         do: struct!(AiKey, Map.take(row, @fields))
  end

  @impl true
  def networks, do: Repo.all(from(k in AiKeySchema, select: k.network_id, order_by: k.network_id))

  @impl true
  def failing do
    Repo.all(
      from(k in AiKeySchema,
        where: not is_nil(k.failure),
        select: k.network_id,
        order_by: k.network_id
      )
    )
  end

  @impl true
  def save(%AiKey{} = key) do
    Repo.insert!(struct!(AiKeySchema, Map.take(key, @fields)),
      on_conflict: {:replace_all_except, [:network_id]},
      conflict_target: :network_id
    )

    :ok
  end

  @impl true
  def delete(network_id) do
    Repo.delete_all(from(k in AiKeySchema, where: k.network_id == ^network_id))
    :ok
  end

  @impl true
  def mark_failed(network_id, revision, at, reason) do
    from(k in of(network_id, revision), where: is_nil(k.failure) or k.failure != ^reason)
    |> Repo.update_all(set: [failed_at: at, failure: reason])

    :ok
  end

  @impl true
  def clear_failure(network_id, revision) do
    from(k in of(network_id, revision), where: not is_nil(k.failure))
    |> Repo.update_all(set: [failed_at: nil, failure: nil])

    :ok
  end

  defp of(network_id, revision),
    do: from(k in AiKeySchema, where: k.network_id == ^network_id and k.updated_at == ^revision)
end
