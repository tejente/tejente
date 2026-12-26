defmodule Tejente.Knowledge.VaultMigrationTest do
  # AD10-AD13 against the stub, which runs everywhere; `vault_migration_s3_test.exs` runs the same against a
  # real server.
  use ExUnit.Case, async: false

  use Tejente.Knowledge.Test.VaultMigrationCase

  alias Tejente.Knowledge.Infrastructure.VaultMigration
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault
  alias Tejente.Knowledge.Test.S3Stub

  defp s3_config do
    stub = S3Stub.start()
    Process.put(:stub, stub)
    stub.config
  end

  test "AD10 what fails on the server is reported, and copied by the next run", ctx do
    documents = for content <- ["first", "second"], do: {deposit(ctx.disk, content), content}
    stub = Process.get(:stub)
    S3Stub.fail(stub, fn method, _ -> if method == "PUT", do: 500 end)

    report = copy(ctx)

    assert length(report.failed) == 2
    assert Enum.all?(report.failed, &(&1.reason =~ "S3"))
    refute inspect(report) =~ "stub-secret"
    assert file_rows() == 0

    S3Stub.fail(stub, fn _, _ -> nil end)
    report = copy(ctx)

    assert length(report.copied) == 2
    assert length(settled_objects(ctx)) == 2
    assert_downloads(ctx, documents)
  end

  test "AD13 an S3 that does not answer deletes nothing", ctx do
    deposit(ctx.disk, "kept on disk")
    copy(ctx)
    before = local_files(ctx)
    S3Stub.fail(Process.get(:stub), fn method, _ -> if method == "GET", do: 500 end)

    assert {:error, {:blocked, _}} = VaultMigration.remove_local(ctx.networks, confirm: true)
    assert local_files(ctx) == before
  end

  test "AD10 reports carry no key and no content", ctx do
    deposit(ctx.disk, "the secret clause")
    report = copy(ctx)
    key = Application.fetch_env!(:tejente_knowledge, DiskVault)[:key]

    refute inspect(report) =~ "the secret clause"
    refute inspect(report) =~ Base.encode64(key)
  end
end
