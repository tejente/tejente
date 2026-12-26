defmodule Tejente.Networks.Settings.Infrastructure.Sealed do
  @moduledoc """
  AES-256-GCM of what the settings of a network keep secret: `iv <> tag <> cipher`. `aad` ties each value to its
  use and its network, and `key` is 32 bytes.
  """

  @spec encrypt(binary(), String.t(), String.t()) :: binary()
  def encrypt(key, aad, plain) do
    iv = :crypto.strong_rand_bytes(12)
    {cipher, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, plain, aad, true)
    iv <> tag <> cipher
  end

  @spec decrypt(binary(), String.t(), binary()) :: {:ok, String.t()} | :error
  def decrypt(key, aad, <<iv::binary-12, tag::binary-16, cipher::binary>>) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, cipher, aad, tag, false) do
      :error -> :error
      plain -> {:ok, plain}
    end
  end

  def decrypt(_key, _aad, _other), do: :error

  @doc "The key of the cipher `module`: `config :tejente_networks, module, key:` (32 bytes in base64)."
  @spec key(module()) :: binary()
  def key(module) do
    :tejente_networks
    |> Application.fetch_env!(module)
    |> Keyword.fetch!(:key)
    |> Base.decode64!()
  end
end
