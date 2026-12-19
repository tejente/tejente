defmodule Tejente.Networks.Settings.Application.UpdateNetworkSettings do
  @moduledoc """
  NS1, NS2: the admin of a network sets its description and the defaults of the whole network: the expiry of
  claims and the write policy preloaded in new areas, the escalation of disputes and the expiry notice.
  Existing areas are never touched; an area's own value wins over these.

  `input`: `actor`, `network` and any of `description`, `default_ttl`, `default_level`,
  `escalation_deadline`, `expiry_warning`. A key not named keeps its value, `nil` clears it. Returns the
  settings as `GetNetworkSettings` does.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Settings.Application.GetNetworkSettings
  alias Tejente.Networks.Settings.Domain.{NetworkDefaults, Settings}
  alias Tejente.NetworksContracts.NetworkSettingsChanged

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps),
         {:ok, changes} <- changes(input),
         {:ok, _} <-
           deps.transaction.run(fn -> apply_changes(deps, network.id.value, changes) end) do
      GetNetworkSettings.run(input, deps)
    end
  end

  defp apply_changes(deps, id, changes) do
    deps.settings.search(id) || create(deps, id)

    with :ok <- deps.settings.update_network_settings(id, changes),
         :ok <- announce(deps, id, changes),
         do: {:ok, changes}
  end

  defp changes(input) do
    case NetworkDefaults.changes(input) do
      {:ok, changes} -> {:ok, changes}
      {:error, field} -> {:error, {:invalid, __MODULE__, field}}
    end
  end

  defp create(deps, id) do
    settings = Settings.new(id, %{})
    :ok = deps.settings.save(settings)
    settings
  end

  defp announce(_deps, _id, changes) when changes == %{}, do: :ok

  defp announce(deps, id, _changes),
    do: deps.event_bus.publish([%NetworkSettingsChanged{network_id: id}])

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
