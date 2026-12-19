defmodule Tejente.Networks.Settings.Application.AdminAreas do
  @moduledoc """
  AR8 (ADR-035): the area tree as its admin edits it, for the MCP `manage_areas` tool. Unlike the core's
  `list_areas`, it reads the network's settings, so it can give what a write needs: the settings `version`
  (optimistic lock), the transient `status` of each area and the ids retired for ever.

  `input`: `actor` (a user or the agent key acting for one), `network`. Returns
  `{:ok, %{areas: [...], version: integer, retired_area_ids: [...]}}`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Settings.Domain.Settings

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps) do
      settings = deps.settings.search(network.id.value) || Settings.new(network.id.value, %{})

      {:ok,
       %{
         areas: settings.areas,
         version: settings.version,
         retired_area_ids: settings.retired_area_ids
       }}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
