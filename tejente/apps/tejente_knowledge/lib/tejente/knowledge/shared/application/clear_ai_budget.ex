defmodule Tejente.Knowledge.Shared.Application.ClearAiBudget do
  @moduledoc "ADR-048: the instance admin removes a network's monthly AI budget."
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("knowledge.ai_cost.manage")

  @spec run(map()) :: :ok | {:error, term()}
  def run(input) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         {:ok, network} <- network(input[:network]) do
      repo().clear_budget(network)
    end
  end

  defp network(id) when is_binary(id) and id != "", do: {:ok, id}
  defp network(_id), do: {:error, :invalid_network}

  defp repo, do: Application.fetch_env!(:tejente_knowledge, :ai_costs_repository)
end
