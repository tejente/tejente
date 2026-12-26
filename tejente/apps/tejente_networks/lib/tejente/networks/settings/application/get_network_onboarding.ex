defmodule Tejente.Networks.Settings.Application.GetNetworkOnboarding do
  @moduledoc """
  ON19, ON20: whether the onboarding of a network is still to be done, for an admin of that network.
  `input`: `actor`, `network`. Returns `{:ok, %{pending: boolean}}`; never pending while suspended.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Networks.Domain.Network

  @spec run(map(), map()) :: {:ok, %{pending: boolean()}} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps),
         do: {:ok, %{pending: Network.onboarding_pending?(network)}}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
