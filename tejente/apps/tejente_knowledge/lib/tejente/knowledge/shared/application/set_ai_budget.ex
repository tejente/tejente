defmodule Tejente.Knowledge.Shared.Application.SetAiBudget do
  @moduledoc """
  ADR-048: the instance admin sets (or updates) a network's monthly AI budget. The limit is an
  alert, not a hard cap: nothing here can stop a call.
  """
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Knowledge.Shared.Domain.{AiBudget, DomainError}
  alias Tejente.Shared.{Actor, Authorization}

  @permission Permissions.fetch!("knowledge.ai_cost.manage")

  @spec run(map()) :: {:ok, AiBudget.t()} | {:error, term()}
  def run(input) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         {:ok, network} <- network(input[:network]),
         {:ok, budget} <-
           AiBudget.new(%{
             network_id: network,
             monthly_limit: input[:monthly_limit],
             alert_at: input[:alert_at],
             updated_at: DateTime.utc_now(),
             updated_by: Actor.principal_id(input[:actor])
           }) do
      :ok = repo().save_budget(budget)
      {:ok, budget}
    end
  rescue
    # TN13: the network was deleted meanwhile
    error in DomainError -> {:error, error}
  end

  defp network(id) when is_binary(id) and id != "", do: {:ok, id}
  defp network(_id), do: {:error, :invalid_network}

  defp repo, do: Application.fetch_env!(:tejente_knowledge, :ai_costs_repository)
end
