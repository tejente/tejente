defmodule Tejente.Networks.Memberships.Application.FindMemberUser do
  @moduledoc """
  AUTH15: the account behind a member of a network, so that an admin can reset its password. Only an admin
  of that network (or the instance admin) may ask, and only for a member of it. The id is for the web to
  hand to `accounts`; no screen shows it. `input`: `actor`, `network`, `actor_id`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Memberships.Domain.Membership

  @spec run(map(), map()) :: {:ok, String.t()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _who} <- Invitations.inviter(input, deps) do
      case deps.memberships.search_actor(network.id.value, input[:actor_id]) do
        %Membership{user_id: user_id} -> {:ok, user_id}
        nil -> {:error, {:not_found, Membership, input[:actor_id]}}
      end
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
