defmodule Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiCreditRepository do
  @moduledoc "Ecto adapter of `AiCreditRepository`: one row per network."
  @behaviour Tejente.Networks.Settings.Domain.AiCreditRepository

  import Ecto.Query, only: [from: 2]

  alias Tejente.Networks.Settings.Domain.AiCredit
  alias Tejente.Networks.Settings.Infrastructure.Persistence.AiCreditSchema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @fields [:network_id, :credit_usd, :granted_at]

  @impl true
  def get(network_id) do
    with %AiCreditSchema{} = row <- Repo.get(AiCreditSchema, network_id), do: credit(row)
  end

  @impl true
  def list,
    do: from(c in AiCreditSchema, order_by: c.network_id) |> Repo.all() |> Enum.map(&credit/1)

  @impl true
  def save(%AiCredit{} = credit) do
    AiCreditSchema
    |> struct!(Map.take(credit, @fields))
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.check_constraint(:credit_usd, name: :network_ai_credits_positive)
    |> Repo.insert!(
      on_conflict: {:replace_all_except, [:network_id]},
      conflict_target: :network_id
    )

    :ok
  end

  @impl true
  def delete(network_id) do
    Repo.delete_all(from(c in AiCreditSchema, where: c.network_id == ^network_id))
    :ok
  end

  defp credit(row), do: struct!(AiCredit, Map.take(row, @fields))
end
