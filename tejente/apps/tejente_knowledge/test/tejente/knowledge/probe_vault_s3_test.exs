defmodule Tejente.Knowledge.ProbeVaultS3Test do
  # ON7: on S3 the probe leaves no object and no record, also when it fails half way. A stub stands in for
  # the server; the test tagged :s3 does it against a real one.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Application.ProbeVault
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, S3, S3Vault}
  alias Tejente.Knowledge.Test.{S3Server, S3Stub, VaultSuite}

  import ExUnit.CaptureLog

  defp counts do
    for table <- ~w(vault_files vault_deletions vault_shredded), into: %{} do
      %{rows: [[count]]} = Repo.query!("SELECT count(*) FROM knowledge.#{table}", [])
      {table, count}
    end
  end

  describe "against the stub" do
    setup do
      {:ok, _} = Application.ensure_all_started(:inets)
      stub = S3Stub.start()
      S3Server.configure!(stub.config)
      {:ok, _} = S3Vault.put(Scope.new("acme"), "kept", VaultSuite.meta(%{}))
      %{stub: stub, objects: Enum.sort(S3Stub.objects(stub)), counts: counts()}
    end

    test "ON7 the bucket and the records are the same before and after", context do
      assert ProbeVault.run(%{vault: S3Vault}) == :ok
      assert Enum.sort(S3Stub.objects(context.stub)) == context.objects
      assert counts() == context.counts
    end

    test "ON7 nothing is left when the file cannot be read back", context do
      S3Stub.fail(context.stub, fn method, _ -> if method == "GET", do: 500 end)

      capture_log(fn ->
        assert ProbeVault.run(%{vault: S3Vault}) == {:error, :read_failed}
      end)

      assert Enum.sort(S3Stub.objects(context.stub)) == context.objects
      assert counts() == context.counts
    end

    test "ON5 a bucket that refuses the write is refused and leaves nothing", context do
      S3Stub.fail(context.stub, fn method, _ -> if method == "PUT", do: 403 end)

      log =
        capture_log(fn ->
          assert ProbeVault.run(%{vault: S3Vault}) == {:error, :write_failed}
        end)

      refute log =~ context.stub.config.secret_key
      assert Enum.sort(S3Stub.objects(context.stub)) == context.objects
    end
  end

  describe "against a real server" do
    @describetag :s3

    setup do
      config = S3Server.ready!(S3Server.config())
      S3Server.configure!(config)
      %{config: config}
    end

    test "ON7 the bucket is as it was", %{config: config} do
      {:ok, before} = S3.list(config, config.prefix)
      assert ProbeVault.run(%{vault: S3Vault}) == :ok
      assert {:ok, ^before} = S3.list(config, config.prefix)
    end
  end
end
