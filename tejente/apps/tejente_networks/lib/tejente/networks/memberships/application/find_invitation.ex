defmodule Tejente.Networks.Memberships.Application.FindInvitation do
  @moduledoc """
  IV2: what the public invitation page shows for a token: the network, who the person will be, the
  e-mail the account is created with (AUTH11) and the expiry. Unknown, expired, used, revoked and deleted-network tokens give the same
  `{:error, :invalid_invitation}`.
  """
  alias Tejente.Networks.Memberships.Domain.Invitation
  alias Tejente.Networks.Networks.Application.Lifecycle

  @spec run(String.t(), map()) :: {:ok, map()} | {:error, :invalid_invitation}
  def run(token, deps \\ deps()) do
    with true <- is_binary(token),
         %Invitation{} = i <- deps.invitations.search_by_hash(Invitation.hash(token)),
         true <- Invitation.open?(i, deps.clock.utc_now()),
         {:ok, id} <- Lifecycle.parse_id(i.network_id),
         {:ok, network} <- Lifecycle.find(deps, id),
         true <- network.status != :deleted do
      {:ok,
       %{
         network: i.network_id,
         network_name: network.name,
         email: i.email,
         actor_id: i.actor_id,
         roles: i.roles,
         admin: i.admin,
         expires_at: i.expires_at
       }}
    else
      _ -> {:error, :invalid_invitation}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
