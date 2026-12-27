defmodule Tejente.Networks.Networks.Application.Removal do
  @moduledoc false
  # TN10: what the deletion of a network by the instance and the one on its date have in common, in one transaction.
  # What the network configured goes with it (settings, mail, AI key and AI credit, members, invitations, roles,
  # its date); the network row stays as a tombstone, so the id cannot be created again and the status `deleted`
  # is final.
  alias Tejente.Networks.Networks.Application.Lifecycle

  def run(deps, network, transition) do
    with {:ok, deleted} <- Lifecycle.transition(deps, network, transition),
         :ok <- purge(deps, network.id.value),
         do: {:ok, deleted}
  end

  defp purge(deps, network_id) do
    with :ok <- deps.settings.delete(network_id),
         :ok <- deps.memberships.delete_all(network_id),
         :ok <- deps.roles.delete_all(network_id),
         :ok <- deps.invitations.delete_all(network_id),
         :ok <- deps.mail_settings.delete(network_id),
         :ok <- deps.expiries.delete(network_id),
         :ok <- deps.ai_keys.delete(network_id),
         do: deps.ai_credits.delete(network_id)
  end
end
