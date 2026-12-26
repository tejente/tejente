defmodule Tejente.Networks.Settings.Infrastructure.NetworkAiKeyCipher do
  @moduledoc """
  The OpenRouter keys of the networks at rest (AIK1), each tied to its network. Its own key
  (`config :tejente_networks, #{inspect(__MODULE__)}, key:`), which a release derives from `SECRET_KEY_BASE`.
  """
  @behaviour Tejente.Networks.Settings.Domain.AiKeyCipher

  alias Tejente.Networks.Settings.Infrastructure.Sealed

  @impl true
  def encrypt(network_id, plain),
    do: Sealed.encrypt(Sealed.key(__MODULE__), aad(network_id), plain)

  @impl true
  def decrypt(network_id, stored),
    do: Sealed.decrypt(Sealed.key(__MODULE__), aad(network_id), stored)

  defp aad(network_id), do: "network-ai-key:" <> network_id
end
