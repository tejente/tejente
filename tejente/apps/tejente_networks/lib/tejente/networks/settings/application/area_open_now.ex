defmodule Tejente.Networks.Settings.Application.AreaOpenNow do
  @moduledoc """
  Whether an area takes writes as the settings stand now: it exists and is not being retired (FM76). Read by
  who writes into it with the lock of the area held, so it reads the settings alone and nothing of the
  members. Internal to the web (no permission: the caller already resolved who writes).
  """

  @spec run(String.t(), String.t(), map()) :: boolean()
  def run(network_id, area_id, deps \\ deps()) do
    case deps.settings.search(network_id) do
      nil -> false
      %{areas: areas} -> Enum.any?(areas, &(&1["id"] == area_id and &1["status"] != "retiring"))
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
