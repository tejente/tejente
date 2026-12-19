defmodule Tejente.Networks.Networks.Application.Lifecycle do
  @moduledoc false
  # Shared steps of the lifecycle use cases: authorize, parse the id, load.
  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}
  alias Tejente.Shared.Authorization

  def with_network(input, deps, permission, fun) do
    with :ok <- Authorization.authorize(input[:actor], permission),
         {:ok, id} <- parse_id(input[:id]),
         {:ok, network} <- find(deps, id) do
      fun.(network)
    end
  end

  def parse_id(raw) do
    case NetworkId.new(raw) do
      {:ok, id} -> {:ok, id}
      {:error, _} -> {:error, {:invalid, Network, :id}}
    end
  end

  def find(deps, id) do
    case deps.repository.search(id) do
      nil -> {:error, {:not_found, Network, id.value}}
      network -> {:ok, network}
    end
  end

  @doc "Applies a state transition and commits it with its events."
  def transition(deps, network, fun) do
    with {:ok, {next, events}} <- fun.(network),
         :ok <- Tejente.Shared.UseCase.commit(deps, next, events),
         do: {:ok, Network.to_primitives(next)}
  end
end
