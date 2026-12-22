defmodule TejenteWeb.VaultConfigTest do
  # AD7: which vault a release starts with. It changes the environment of the node while it reads.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, S3Vault}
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
    assert config[:tejente_knowledge][:vault] == nil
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

  test "AD7 a missing S3 variable stops the start naming it" do
    for name <- Map.keys(@s3) -- ["TEJENTE_VAULT_BACKEND"] do
      error = assert_raise RuntimeError, fn -> VaultStart.read(Map.delete(@s3, name)) end
      assert error.message =~ name
      refute error.message =~ "secret-value"
    end
  end
end
