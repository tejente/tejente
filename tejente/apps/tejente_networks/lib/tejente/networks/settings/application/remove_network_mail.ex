defmodule Tejente.Networks.Settings.Application.RemoveNetworkMail do
  @moduledoc """
  ML5: an administrator of a network stops using its own mail: it goes back to the one of the instance.
  Removing what is not there changes nothing. `input`: `actor`, `network`.
  """
  alias Tejente.Networks.Networks.Domain.Network
  alias Tejente.Networks.Settings.Application.NetworkMailAccess

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- NetworkMailAccess.admin(input, deps) do
      if Network.writable?(network),
        do: remove(network.id.value, caller, deps),
        else: {:error, {:network_suspended, network.id.value}}
    end
  end

  defp remove(id, caller, deps) do
    deps.transaction.run(fn ->
      with %{provider: provider} <- deps.mail_settings.get(id) do
        :ok = deps.mail_settings.delete(id)
        :ok = NetworkMailAccess.log(deps, id, caller, "removed", provider)
      end

      {:ok, :removed}
    end)
    |> case do
      {:ok, _} -> :ok
      error -> error
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
