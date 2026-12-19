defmodule Tejente.Networks.Settings.Application.UpdateNetworkProfile do
  @moduledoc """
  NS1, NS2: the admin of a network saves its name and its settings in one go (the settings screen has one
  Guardar). Both changes commit together or neither does: a refused setting leaves the old name.

  `input`: `actor`, `network`, `name` and any key of `UpdateNetworkSettings`. Returns the settings as
  `GetNetworkSettings` does.
  """
  alias Tejente.Networks.Settings.Application.{RenameNetwork, UpdateNetworkSettings}

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    deps.transaction.run(fn ->
      with {:ok, _} <- RenameNetwork.run(input, deps), do: UpdateNetworkSettings.run(input, deps)
    end)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
