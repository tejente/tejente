defmodule Tejente.Knowledge.Secrets.Infrastructure.VaultKeyCipher do
  @moduledoc """
  Requested secrets at rest (ADR-104): AES-256-GCM with a random IV, under a key of the network derived from
  the master key of the vault with a context of its own (`knowledge-secrets:v1:`), so it is never a key of the
  vault's files. The network and the id of the request are the additional data.

  The master key is the one of `DiskVault`'s configuration, which both vault backends (`disk` and `s3`) read.
  """
  @behaviour Tejente.Knowledge.Secrets.Domain.SecretCipher

  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault

  @tag_bytes 16

  @impl true
  def available?(_scope), do: master() != nil

  @impl true
  def seal(scope, id, plaintext) do
    case master() do
      nil ->
        {:error, :no_key}

      master ->
        iv = :crypto.strong_rand_bytes(12)

        {data, tag} =
          :crypto.crypto_one_time_aead(
            :aes_256_gcm,
            key(master, scope),
            iv,
            plaintext,
            aad(scope, id),
            @tag_bytes,
            true
          )

        {:ok, %{ciphertext: data <> tag, iv: iv}}
    end
  end

  @impl true
  def open(scope, id, ciphertext, iv) do
    case master() do
      nil ->
        {:error, :no_key}

      master ->
        {data, tag} = :erlang.split_binary(ciphertext, byte_size(ciphertext) - @tag_bytes)
        key = key(master, scope)

        case :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, data, aad(scope, id), tag, false) do
          :error -> {:error, :cannot_open}
          plaintext -> {:ok, plaintext}
        end
    end
  end

  defp master do
    case Application.get_env(:tejente_knowledge, DiskVault, [])[:key] do
      key when is_binary(key) and byte_size(key) == 32 -> key
      _ -> nil
    end
  end

  defp key(master, scope),
    do: :crypto.mac(:hmac, :sha256, master, "knowledge-secrets:v1:" <> scope.network_id)

  # neither a network id nor the id of a request holds a `|`
  defp aad(scope, id), do: "tejente-secret-request|v1|#{scope.network_id}|#{id}"
end
