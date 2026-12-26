defmodule Tejente.Networks.Networks.Application.DeleteNetwork do
  @moduledoc "TN5/TN6/TN10: delete a network and purge its settings and memberships (instance admin only). Repeating it changes nothing."
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{Lifecycle, Permissions, Removal}
  alias Tejente.Networks.Networks.Domain.Network

  @permission Permissions.fetch!("networks.network.delete")

  @impl true
  def run(input, deps \\ deps()) do
    Lifecycle.with_network(input, deps, @permission, fn network ->
      deps.transaction.run(fn -> Removal.run(deps, network, &Network.delete/1) end)
    end)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
