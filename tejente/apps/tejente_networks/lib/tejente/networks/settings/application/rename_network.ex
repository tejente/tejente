defmodule Tejente.Networks.Settings.Application.RenameNetwork do
  @moduledoc """
  NS1: the admin of a network gives it another name. The id never changes (it forms the agents' address).
  `input`: `actor`, `network`, `name`. Returns `{:ok, %{id, name, status}}`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Networks.Domain.Network

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps),
         {:ok, name} <- name(input[:name]),
         {:ok, {renamed, events}} <- Network.rename(network, name),
         :ok <- Tejente.Shared.UseCase.commit(deps, renamed, events) do
      {:ok, Network.to_primitives(renamed)}
    end
  end

  defp name(name) when is_binary(name) do
    case String.trim(name) do
      "" -> {:error, {:invalid, Network, :name}}
      trimmed -> {:ok, trimmed}
    end
  end

  defp name(_name), do: {:error, {:invalid, Network, :name}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
