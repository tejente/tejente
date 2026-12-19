defmodule Tejente.Networks.Networks.Application.ResumeNetwork do
  @moduledoc "TN5/TN6: resume a network (instance admin only). Repeating it changes nothing."
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{Lifecycle, Permissions}
  alias Tejente.Networks.Networks.Domain.Network

  @permission Permissions.fetch!("networks.network.resume")

  @impl true
  def run(input, deps \\ deps()) do
    Lifecycle.with_network(input, deps, @permission, fn network ->
      Lifecycle.transition(deps, network, &Network.resume/1)
    end)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
