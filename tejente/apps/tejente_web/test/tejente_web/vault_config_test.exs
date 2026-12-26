defmodule TejenteWeb.VaultConfigTest do
  # AD7: which vault a release starts with. It changes the environment of the node while it reads.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Secrets.Infrastructure.VaultKeyCipher
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, NetworkStatusSubscriber, S3Vault}
  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault.Cleaner
  alias TejenteWeb.Test.VaultStart

  @s3 %{
    "TEJENTE_VAULT_BACKEND" => "s3",
    "TEJENTE_S3_ENDPOINT" => "https://s3.example.com",
    "TEJENTE_S3_BUCKET" => "files",
    "TEJENTE_S3_REGION" => "eu-west-1",
    "TEJENTE_S3_ACCESS_KEY" => "access-value",
    "TEJENTE_S3_SECRET_KEY" => "secret-value"
  }

  test "AD7 with no new variable the vault is on disk and nothing of S3 is configured" do
    config = VaultStart.read(%{})

    assert config[:tejente_web][TejenteWeb.Composition][:vault] == DiskVault
    assert config[:tejente_knowledge][DiskVault][:dir] == "/tmp/none"
    assert config[:tejente_knowledge][S3Vault] == nil
    assert config[:tejente_knowledge][Cleaner] == nil
  end

  # the vault the subscriber of a release started with `vars` purges a deleted network with
  defp purge_vault(vars) do
    previous = Application.fetch_env(:tejente_knowledge, :vault)
    config = VaultStart.read(vars)

    on_exit(fn ->
      case previous do
        {:ok, vault} -> Application.put_env(:tejente_knowledge, :vault, vault)
        :error -> Application.delete_env(:tejente_knowledge, :vault)
      end
    end)

    case Keyword.fetch(config[:tejente_knowledge], :vault) do
      {:ok, vault} -> Application.put_env(:tejente_knowledge, :vault, vault)
      :error -> Application.delete_env(:tejente_knowledge, :vault)
    end

    {NetworkStatusSubscriber.deps("acme").vault,
     config[:tejente_web][TejenteWeb.Composition][:vault]}
  end

  test "TN10 on disk a deleted network is purged from the vault that keeps the files" do
    assert purge_vault(%{}) == {DiskVault, DiskVault}
  end

  test "TN10 AD8 on s3 a deleted network is purged from the vault that keeps the files" do
    assert purge_vault(@s3) == {S3Vault, S3Vault}
  end

  test "AD7 s3 serves and purges with the S3 vault, and runs the job that removes objects" do
    config = VaultStart.read(@s3)

    assert config[:tejente_web][TejenteWeb.Composition][:vault] == S3Vault
    assert config[:tejente_knowledge][:vault] == S3Vault
    assert config[:tejente_knowledge][S3Vault][:s3].bucket == "files"
    assert config[:tejente_knowledge][DiskVault][:dir] == "/tmp/none"
    assert config[:tejente_knowledge][Cleaner] == [interval: 60_000]
    refute inspect(config[:tejente_knowledge][S3Vault]) =~ "secret-value"

    assert VaultStart.read(Map.put(@s3, "TEJENTE_JOBS_INTERVAL", "0"))[:tejente_knowledge][
             Cleaner
           ] ==
             nil
  end

  # AD9, ADR-104: requested secrets are sealed under the master key, which a release reads for both backends
  defp seals_with(config) do
    previous = Application.get_env(:tejente_knowledge, DiskVault)
    Application.put_env(:tejente_knowledge, DiskVault, config[:tejente_knowledge][DiskVault])

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, DiskVault, previous),
        else: Application.delete_env(:tejente_knowledge, DiskVault)
    end)

    scope = Scope.new("acme")
    assert VaultKeyCipher.available?(scope)
    assert {:ok, %{ciphertext: sealed, iv: iv}} = VaultKeyCipher.seal(scope, "req-1", "a secret")
    assert VaultKeyCipher.open(scope, "req-1", sealed, iv) == {:ok, "a secret"}
  end

  test "AD9 s3 starts with no directory of the disk vault, and requested secrets work" do
    config = VaultStart.read(Map.put(@s3, "TEJENTE_VAULT_DIR", ""))

    assert config[:tejente_web][TejenteWeb.Composition][:vault] == S3Vault
    assert config[:tejente_knowledge][DiskVault][:dir] == nil
    seals_with(config)
  end

  test "AD9 on disk the directory is still needed, and requested secrets work with it" do
    seals_with(VaultStart.read(%{}))

    error = assert_raise RuntimeError, fn -> VaultStart.read(%{"TEJENTE_VAULT_DIR" => ""}) end
    assert error.message =~ "TEJENTE_VAULT_DIR"
  end

  test "AD7 a missing S3 variable stops the start naming it" do
    for name <- Map.keys(@s3) -- ["TEJENTE_VAULT_BACKEND"] do
      error = assert_raise RuntimeError, fn -> VaultStart.read(Map.delete(@s3, name)) end
      assert error.message =~ name
      refute error.message =~ "secret-value"
    end
  end
end
