defmodule Tejente.Networks.Settings.Application.RemoveNetworkAiKey do
  @moduledoc """
  AIK1: an administrator of a network stops paying its AI with its own key: it goes back to the one of the
  instance. Removing what is not there changes nothing. `input`: `actor`, `network`.
  """
  alias Tejente.Networks.Settings.Application.NetworkAiKeyAccess

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- NetworkAiKeyAccess.admin(input, deps),
         :ok <- NetworkAiKeyAccess.writable(network),
         {:ok, _} <- remove(network.id.value, caller, deps),
         do: :ok
  end

  defp remove(id, caller, deps) do
    deps.transaction.run(fn ->
      if deps.ai_keys.get(id) do
        :ok = deps.ai_keys.delete(id)
        :ok = NetworkAiKeyAccess.log(deps, id, caller, "removed")
      end

      {:ok, :removed}
    end)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
