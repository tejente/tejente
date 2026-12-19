defmodule Tejente.Networks.Memberships.Application.ListMyNetworks do
  @moduledoc """
  WB5: the networks a user belongs to, with the network's name and status and the user's actor and
  roles in each, and the network's description (NS7) (the picker and the network menu of the web). A deleted network is not listed. The
  instance admin has no memberships, so its list is empty.
  """
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Domain.NetworkId

  @spec run(String.t(), map()) :: {:ok, [map()]}
  def run(user_id, deps \\ deps()) do
    now = deps.clock.utc_now()

    networks =
      for m <- deps.memberships.list_for_user(user_id),
          network = deps.repository.search(NetworkId.new!(m.network_id)),
          network.status != :deleted do
        %{
          id: network.id.value,
          name: network.name,
          description: description(deps, network.id.value),
          status: network.status,
          actor_id: m.actor_id,
          kind: m.kind,
          roles: Membership.active_roles(m, now),
          admin: m.admin
        }
      end

    {:ok, Enum.sort_by(networks, &String.downcase(&1.name))}
  end

  defp description(deps, id) do
    case deps.settings.search(id) do
      nil -> nil
      settings -> settings.description
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
