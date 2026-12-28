defmodule Tejente.Networks.Memberships.Application.ResolveMember do
  @moduledoc """
  ID1: resolves `(user, network)` to the domain actor the user acts as, with its
  kind, roles and the network status (the edge rejects writes while suspended).
  Without a membership, or in a deleted network, the answer is `:not_member`: the
  instance admin has no membership, so it never reads claims (TN6).
  """
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Application.Lifecycle

  @spec run(map(), map()) :: {:ok, map()} | {:error, :not_member}
  def run(input, deps \\ deps()) do
    with {:ok, id} <- Lifecycle.parse_id(input[:network]),
         {:ok, network} <- Lifecycle.find(deps, id),
         true <- network.status != :deleted,
         %{} = m <- deps.memberships.search(input[:user_id], id.value) do
      {:ok,
       %{
         network: id.value,
         network_status: network.status,
         actor: %{
           id: m.actor_id,
           kind: m.kind,
           roles: Membership.active_roles(m, deps.clock.utc_now())
         },
         admin: m.admin,
         # OG5: nil for a membership from before it was kept
         joined_at: m.joined_at,
         wake_on_handoff: m.wake_on_handoff
       }}
    else
      _ -> {:error, :not_member}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
