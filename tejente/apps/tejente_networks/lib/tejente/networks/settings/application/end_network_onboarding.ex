defmodule Tejente.Networks.Settings.Application.EndNetworkOnboarding do
  @moduledoc """
  ON19, ON20: an admin of a network ends its onboarding, once for everybody. Ending it again changes
  nothing: the first date stays, also with two at once (the store writes only an empty one). A suspended
  network takes no writes (TN5): `{:error, {:network_suspended, id}}`. `input`: `actor`, `network`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Networks.Domain.Network

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps),
         :ok <- writable(network),
         do: deps.repository.end_onboarding(network.id, deps.clock.utc_now())
  end

  defp writable(network) do
    if Network.writable?(network),
      do: :ok,
      else: {:error, {:network_suspended, network.id.value}}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
