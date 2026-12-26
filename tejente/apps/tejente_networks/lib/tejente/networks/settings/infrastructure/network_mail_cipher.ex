defmodule Tejente.Networks.Settings.Infrastructure.NetworkMailCipher do
  @moduledoc """
  AES-256-GCM of the secrets of the mail of the networks (ML5), with the network as additional data: the row of
  one does not open with the identity of another. `config :tejente_networks, #{inspect(__MODULE__)}, key:` (32
  bytes in base64), which a release derives from `SECRET_KEY_BASE`.
  """
  @behaviour Tejente.Networks.Settings.Domain.MailSecretCipher

  alias Tejente.Networks.Settings.Infrastructure.Sealed

  @impl true
  def encrypt(network_id, plain),
    do: Sealed.encrypt(Sealed.key(__MODULE__), aad(network_id), plain)

  @impl true
  def decrypt(network_id, stored),
    do: Sealed.decrypt(Sealed.key(__MODULE__), aad(network_id), stored)

  defp aad(network_id), do: "network-mail:" <> network_id
end
