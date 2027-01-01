defmodule Tejente.Networks.Memberships.Application.DiscardAwaiting do
  @moduledoc """
  NI20 (ADR-159): an administrator discards one who waits: they do not come. Their invitation stops working,
  their actor id is reserved for ever, as of a member who left, and `MemberRemoved` is published so that the
  core drops what followed them. What they wrote stays, under their actor id.

  `input`: `actor`, `network`, `actor_id`.
  """
  alias Tejente.Networks.Memberships.Application.{Awaiting, Invitations}
  alias Tejente.NetworksContracts.MemberRemoved

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps) do
      deps.transaction.run(fn -> discard(deps, network.id.value, caller.actor_id, input) end)
    end
  end

  defp discard(deps, net, by, input) do
    :ok = Awaiting.lock(deps, net)

    with {:ok, %{actor_id: actor_id}} <- Awaiting.find(deps, net, input[:actor_id]) do
      :ok = Awaiting.revoke(deps, net, actor_id, by)
      :ok = deps.memberships.remove_awaiting(net, actor_id)
      :ok = deps.memberships.reserve_actor(net, actor_id)

      :ok =
        Invitations.log(deps, net, %{event: "member.awaiting_discarded", by: by, on: actor_id})

      deps.event_bus.publish([%MemberRemoved{network_id: net, actor_id: actor_id}])
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
