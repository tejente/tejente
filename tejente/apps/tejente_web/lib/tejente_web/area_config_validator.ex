defmodule TejenteWeb.AreaConfigValidator do
  @moduledoc """
  The adapter of `Tejente.Networks.Settings.Domain.AreaConfigValidator`: the core's own parser decides whether an
  area list is a valid configuration, so `networks` can never save what the core cannot load.
  """
  @behaviour Tejente.Networks.Settings.Domain.AreaConfigValidator

  alias Tejente.Knowledge.Shared.Domain.NetworkConfig

  @impl true
  def validate([]), do: :ok

  def validate(areas) do
    case NetworkConfig.parse(%{"areas" => areas, "actors" => []}) do
      {:ok, _config} -> :ok
      {:error, problems} -> {:error, problems}
    end
  end
end
