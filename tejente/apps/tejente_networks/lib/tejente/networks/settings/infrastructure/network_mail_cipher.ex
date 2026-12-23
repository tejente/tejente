defmodule Tejente.Networks.Settings.Infrastructure.NetworkMailCipher do
  @moduledoc """
  AES-256-GCM of the secrets of the mail of the networks (ML5), with the network as additional data: the row of
  one does not open with the identity of another. `config :tejente_networks, #{inspect(__MODULE__)}, key:` (32
  bytes in base64), which a release derives from `SECRET_KEY_BASE`.
  """
  @behaviour Tejente.Networks.Settings.Domain.MailSecretCipher

  @impl true
  def encrypt(network_id, plain) do
    iv = :crypto.strong_rand_bytes(12)

    {cipher, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key(), iv, plain, aad(network_id), true)

    iv <> tag <> cipher
  end

  @impl true
  def decrypt(network_id, <<iv::binary-12, tag::binary-16, cipher::binary>>) do
    case :crypto.crypto_one_time_aead(
           :aes_256_gcm,
           key(),
           iv,
           cipher,
           aad(network_id),
           tag,
           false
         ) do
      :error -> :error
      plain -> {:ok, plain}
    end
  end

  def decrypt(_network_id, _other), do: :error

  defp aad(network_id), do: "network-mail:" <> network_id

  defp key do
    :tejente_networks
    |> Application.fetch_env!(__MODULE__)
    |> Keyword.fetch!(:key)
    |> Base.decode64!()
  end
end
