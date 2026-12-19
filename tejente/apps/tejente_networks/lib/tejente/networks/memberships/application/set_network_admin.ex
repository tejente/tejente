defmodule Tejente.Networks.Memberships.Application.SetNetworkAdmin do
  @moduledoc """
  MB1: a network admin names or removes another admin of its network. The network is never left without
  one: demoting the last admin is refused (`{:error, :last_admin}`), also when two admins demote each
  other at once (the memberships of the network are locked while the rule is checked).

  `input`: `actor` (the calling user), `network`, `actor_id` (the member to change) and `admin` (boolean).
  """
  alias Tejente.Networks.Memberships.Application.{Invitations, NetworkAdmin}
  alias Tejente.Networks.Networks.Application.Lifecycle

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, id} <- Lifecycle.parse_id(input[:network]),
         {:ok, network} <- Lifecycle.find(deps, id),
         :ok <- not_deleted(network),
         {:ok, caller} <- NetworkAdmin.authorize(input[:actor], id.value, deps) do
      deps.transaction.run(fn -> change(deps, id.value, caller, input) end)
    end
  end

  defp change(deps, network, caller, input) do
    members = deps.memberships.list_locked(network)
    target = Enum.find(members, &(&1.actor_id == input[:actor_id]))
    admin? = input[:admin] == true

    cond do
      is_nil(target) -> {:error, {:not_found, :member, input[:actor_id]}}
      target.admin == admin? -> {:ok, target}
      not admin? and Enum.count(members, & &1.admin) <= 1 -> {:error, :last_admin}
      true -> save(deps, caller, %{target | admin: admin?})
    end
  end

  defp save(deps, caller, member) do
    with :ok <- deps.memberships.update(member),
         :ok <-
           Invitations.log(deps, member.network_id, %{
             event: "member.updated",
             by: caller.actor_id,
             on: member.actor_id,
             detail: %{"changed" => ["admin"], "admin" => member.admin}
           }),
         do: {:ok, member}
  end

  defp not_deleted(%{status: :deleted, id: id}), do: {:error, {:network_deleted, id.value}}
  defp not_deleted(_network), do: :ok

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
