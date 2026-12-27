defmodule Tejente.Networks.Settings.Application.GetNetworkAiKey do
  @moduledoc """
  AIK1: what an administrator of a network sees of its OpenRouter key: its last four characters, when it was saved
  and since when and why it fails. `input`: `actor`, `network`. `{:ok, %{required?:, credit?:, key:}}`: `key` is
  `nil` when the network has none of its own, `required?` says whether the instance does not pay it for want of one
  (AIK6) and `credit?` whether it has an AI credit, which pays while it has no key (AIK7). One that cannot be
  read is told as the failure `"unreadable"`.
  """
  alias Tejente.Networks.Networks.Domain.Network
  alias Tejente.Networks.Settings.Application.NetworkAiKeyAccess

  @spec run(map(), map()) ::
          {:ok, %{required?: boolean(), credit?: boolean(), key: map() | nil}} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- NetworkAiKeyAccess.admin(input, deps) do
      {:ok,
       %{
         required?: Network.own_ai_key_required?(network),
         credit?: deps.ai_credits.get(network.id.value) != nil,
         key: view(deps.ai_keys.get(network.id.value), deps)
       }}
    end
  end

  defp view(nil, _deps), do: nil

  defp view(key, deps) do
    failure =
      case deps.ai_key_cipher.decrypt(key.network_id, key.secret) do
        {:ok, _plain} -> key.failure
        :error -> "unreadable"
      end

    %{last4: key.last4, saved_at: key.updated_at, failed_at: key.failed_at, failure: failure}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
