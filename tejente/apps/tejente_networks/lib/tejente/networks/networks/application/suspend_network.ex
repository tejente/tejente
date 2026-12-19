defmodule Tejente.Networks.Networks.Application.SuspendNetwork do
  @moduledoc "TN5/TN6: suspend a network (instance admin only). Repeating it changes nothing."
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{Lifecycle, Permissions}
  alias Tejente.Networks.Networks.Domain.Network

  @permission Permissions.fetch!("networks.network.suspend")

  @impl true
  def run(input, deps \\ deps()) do
    Lifecycle.with_network(input, deps, @permission, fn network ->
      Lifecycle.transition(deps, network, &Network.suspend/1)
    end)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
