defmodule Tejente.Networks.Networks.Application.DeleteNetwork do
  @moduledoc "TN5/TN6/TN10: delete a network and purge its settings and memberships (instance admin only). Repeating it changes nothing."
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{Lifecycle, Permissions}
  alias Tejente.Networks.Networks.Domain.Network

  @permission Permissions.fetch!("networks.network.delete")

  @impl true
  def run(input, deps \\ deps()) do
    Lifecycle.with_network(input, deps, @permission, fn network ->
      deps.transaction.run(fn -> delete(deps, network) end)
    end)
  end

  defp delete(deps, network) do
    with {:ok, deleted} <- Lifecycle.transition(deps, network, &Network.delete/1),
         :ok <- purge(deps, network.id.value),
         do: {:ok, deleted}
  end

  # TN10: what the network configured goes with it (settings, mail and AI key, members, invitations, roles); the
  # network row stays as a tombstone, so the id cannot be created again and the status `deleted` is final.
  defp purge(deps, network_id) do
    with :ok <- deps.settings.delete(network_id),
         :ok <- deps.memberships.delete_all(network_id),
         :ok <- deps.roles.delete_all(network_id),
         :ok <- deps.invitations.delete_all(network_id),
         :ok <- deps.mail_settings.delete(network_id),
         do: deps.ai_keys.delete(network_id)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
