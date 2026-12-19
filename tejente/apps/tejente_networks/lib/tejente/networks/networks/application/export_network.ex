defmodule Tejente.Networks.Networks.Application.ExportNetwork do
  @moduledoc """
  TN6: the instance admin exports a network's configuration in the `network.json`
  seed format (ADR-032): its areas and policies and its members as actors. It
  never contains claims, and never the encryption key.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Application.{Lifecycle, Permissions}
  alias Tejente.Networks.Networks.Domain.Network
  alias Tejente.Networks.Settings.Domain.Settings

  @permission Permissions.fetch!("networks.network.export")

  @impl true
  def run(input, deps \\ deps()) do
    Lifecycle.with_network(input, deps, @permission, fn network ->
      settings = deps.settings.search(network.id.value) || Settings.new(network.id.value, %{})
      now = deps.clock.utc_now()

      actors =
        for m <- deps.memberships.list(network.id.value),
            do: %{
              "id" => m.actor_id,
              "kind" => Atom.to_string(m.kind),
              "roles" => Membership.active_roles(m, now)
            }

      {:ok,
       %{
         "network" => Network.to_primitives(network),
         "areas" => settings.areas,
         "actors" => actors
       }}
    end)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
