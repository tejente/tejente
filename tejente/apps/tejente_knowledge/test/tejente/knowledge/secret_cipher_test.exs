defmodule Tejente.Knowledge.SecretCipherTest do
  # OS25, ADR-104: the encryption at rest of a requested secret, with the master key of the vault.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Secrets.Infrastructure.VaultKeyCipher
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, VaultSeal}

  @master :binary.copy(<<7>>, 32)

  setup do
    previous = Application.get_env(:tejente_knowledge, DiskVault)
    Application.put_env(:tejente_knowledge, DiskVault, key: @master, dir: "unused")

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, DiskVault, previous),
        else: Application.delete_env(:tejente_knowledge, DiskVault)
    end)

    %{net: Scope.new("estudio"), other: Scope.new("globex")}
  end

  test "OS25 seals with a random IV under AES-256-GCM, bound to the network and the secret", %{
    net: net,
    other: other
  } do
    assert VaultKeyCipher.available?(net)
    {:ok, sealed} = VaultKeyCipher.seal(net, "secretreq_1", "the text")
    {:ok, again} = VaultKeyCipher.seal(net, "secretreq_1", "the text")

    assert byte_size(sealed.iv) == 12
    assert byte_size(sealed.ciphertext) == byte_size("the text") + 16
    refute sealed.iv == again.iv
    refute sealed.ciphertext == again.ciphertext

    open = &VaultKeyCipher.open(&1, &2, sealed.ciphertext, sealed.iv)
    assert open.(net, "secretreq_1") == {:ok, "the text"}
    assert open.(net, "secretreq_2") == {:error, :cannot_open}
    assert open.(other, "secretreq_1") == {:error, :cannot_open}
  end

  test "OS25 its keys are not the vault's: another context, a key of each network", %{net: net} do
    {:ok, sealed} = VaultKeyCipher.seal(net, "secretreq_1", "the text")
    {data, tag} = :erlang.split_binary(sealed.ciphertext, byte_size(sealed.ciphertext) - 16)
    aad = "tejente-secret-request|v1|estudio|secretreq_1"

    opens = fn key ->
      :crypto.crypto_one_time_aead(:aes_256_gcm, key, sealed.iv, data, aad, tag, false)
    end

    derived = :crypto.mac(:hmac, :sha256, @master, "knowledge-secrets:v1:estudio")
    assert opens.(derived) == "the text"
    assert opens.(VaultSeal.network_key(@master, "estudio")) == :error
    assert opens.(@master) == :error
  end

  test "OS25 without a usable vault key it refuses and seals nothing", %{net: net} do
    for config <- [nil, [], [key: nil], [key: "short"]] do
      if config,
        do: Application.put_env(:tejente_knowledge, DiskVault, config),
        else: Application.delete_env(:tejente_knowledge, DiskVault)

      refute VaultKeyCipher.available?(net), inspect(config)
      assert VaultKeyCipher.seal(net, "secretreq_1", "x") == {:error, :no_key}
      assert VaultKeyCipher.open(net, "secretreq_1", <<0::160>>, <<0::96>>) == {:error, :no_key}
    end
  end
end
