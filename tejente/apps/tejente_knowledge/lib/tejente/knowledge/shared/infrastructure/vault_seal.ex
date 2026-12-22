defmodule Tejente.Knowledge.Shared.Infrastructure.VaultSeal do
  @moduledoc """
  The encryption of the vault, the same wherever its files are kept (AD1, AD7, ADR-031): each network has a
  key derived from the master key, which wraps the key of each file, and every seal is AES-256-GCM bound to
  the ref, so a file swapped for another does not open.
  """

  @doc "The key of a network."
  @spec network_key(binary(), String.t()) :: binary()
  def network_key(master, network_id),
    do: :crypto.mac(:hmac, :sha256, master, "knowledge-vault:" <> network_id)

  @doc "What binds the blocks of a file (`BlockFile`) to its ref."
  @spec object_aad(String.t()) :: String.t()
  def object_aad(ref), do: "knowledge-vault:blocks-v1:" <> ref

  @doc "iv (12) <> tag (16) <> ciphertext, bound to the ref."
  @spec seal(binary(), binary(), String.t()) :: binary()
  def seal(plain, key, ref) do
    iv = :crypto.strong_rand_bytes(12)
    {cipher, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, plain, ref, true)
    iv <> tag <> cipher
  end

  @doc "What `seal/3` sealed; raises when it does not open."
  @spec open(binary(), binary(), String.t()) :: binary()
  def open(<<iv::binary-12, tag::binary-16, cipher::binary>>, key, ref) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, cipher, ref, tag, false) do
      :error -> cannot_open(ref)
      plain -> plain
    end
  end

  def open(_sealed, _key, ref), do: cannot_open(ref)

  @spec cannot_open(String.t()) :: no_return()
  def cannot_open(ref), do: raise("vault file #{ref} cannot be opened")
end
