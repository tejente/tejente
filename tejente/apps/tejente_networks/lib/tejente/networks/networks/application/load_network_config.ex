defmodule Tejente.Networks.Networks.Application.LoadNetworkConfig do
  @moduledoc """
  What the edge needs to serve a request in a network: the `network.json` shape of its areas and
  its members as actors (ADR-031/032), and the network status. Internal to the web (no permission:
  the caller already resolved the membership); never exposes the encryption key.
  `defaults` is what the whole network fixes for the core to resolve (escalation, expiry notice; NS3).
  `matrix` is what the roles add to the areas: their cells and the visibility set by hand (ADR-065).
  `roles` are the ids of the roles of the catalog that are not archived (ADR-080).
  `description` is the network's own (NS1), for the text of its skill (ADR-084).
  """
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Application.Lifecycle
  alias Tejente.Networks.Roles.Domain.Matrix
  alias Tejente.Networks.Settings.Domain.{NetworkDefaults, Settings}

  @spec run(String.t(), map()) :: {:ok, map()} | {:error, term()}
  def run(network_id, deps \\ deps()) do
    with {:ok, id} <- Lifecycle.parse_id(network_id),
         {:ok, network} <- Lifecycle.find(deps, id) do
      settings = deps.settings.search(id.value) || Settings.new(id.value, %{})
      now = deps.clock.utc_now()

      # SPRINT-030: an assignment whose `until` was reached no longer applies, with no sweep needed. The
      # memberships are read once (no extra query on the access path).
      # those of an imported network who wait are named, own areas and hold works, and have no access
      actors =
        for(m <- deps.memberships.list(id.value), do: actor(m, now)) ++
          for(m <- deps.memberships.awaiting(id.value), do: waiting(m, now))

      roles = deps.roles.list(id.value)

      {:ok,
       %{
         name: network.name,
         description: settings.description,
         status: network.status,
         areas: settings.areas,
         actors: actors,
         matrix: matrix(deps, id.value, settings.areas, roles),
         roles: catalog(roles),
         version: settings.version,
         defaults: NetworkDefaults.config(settings)
       }}
    end
  end

  # `admin` only when the member has it: it is what governs the skill of the network (ADR-083)
  defp actor(m, now) do
    actor = %{
      "id" => m.actor_id,
      "kind" => Atom.to_string(m.kind),
      "roles" => Membership.active_roles(m, now)
    }

    if m.admin, do: Map.put(actor, "admin", true), else: actor
  end

  defp waiting(m, now) do
    %{
      "id" => m.actor_id,
      "kind" => Atom.to_string(m.kind),
      "roles" => Membership.active_roles(struct(Membership, m), now),
      "awaiting" => true
    }
  end

  defp matrix(deps, network, areas, roles) do
    visibility = deps.roles.visibility(network)
    cells = deps.roles.cells(network)

    %{
      "cells" => Matrix.role_cells(areas, roles, cells, visibility),
      "visibility" => Matrix.restricted(areas, visibility),
      "closed" => Matrix.closed(visibility)
    }
  end

  # the roles of the catalog that can be named (ADR-080)
  defp catalog(roles), do: for(role <- roles, role.state == :active, do: role.id)

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
