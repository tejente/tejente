defmodule TejenteWeb.VaultMigrationReleaseTest do
  # AD10, AD13: the two commands of the release, with the networks of the `networks` context, the stub as S3 and
  # a new temporary directory as disk vault.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, S3Vault}
  alias Tejente.Knowledge.Test.S3Stub
  alias Tejente.Networks.Networks.Application.DeleteNetwork
  alias TejenteWeb.Release

  @meta %{name: "a.txt", media_type: "text/plain", area: "projects", visibility: "area"}

  setup_all do: real_connections()

  setup do
    {:ok, _} = Application.ensure_all_started(:inets)
    stub = S3Stub.start()
    dir = Path.join(System.tmp_dir!(), "release-vault-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    before =
      for key <- [DiskVault, S3Vault], do: {key, Application.get_env(:tejente_knowledge, key)}

    Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: :binary.copy(<<9>>, 32))
    Application.put_env(:tejente_knowledge, S3Vault, s3: stub.config)

    on_exit(fn ->
      File.rm_rf!(dir)

      for {key, value} <- before do
        if value,
          do: Application.put_env(:tejente_knowledge, key, value),
          else: Application.delete_env(:tejente_knowledge, key)
      end
    end)

    # what another test copied from a directory that is gone
    Tejente.Knowledge.Shared.Infrastructure.Repo.query!(
      "TRUNCATE knowledge.vault_files, knowledge.vault_shredded, knowledge.vault_deletions"
    )

    network = create_network("vault-#{System.unique_integer([:positive])}")
    %{dir: dir, stub: stub, network: network}
  end

  defp on_disk(network, content),
    do: elem(DiskVault.put(Scope.new(network), content, @meta), 1).ref

  test "AD10 copies and says what it did, without keys or content", ctx do
    ref = on_disk(ctx.network, "the secret clause")

    output = capture_io(fn -> assert :ok = Release.copy_vault_to_s3() end)

    assert output =~ "copied: 1"
    assert output =~ "failed: 0"
    refute output =~ "secret clause"
    refute output =~ "stub-secret"
    refute output =~ Base.encode64(:binary.copy(<<9>>, 32))
    assert %{content: "the secret clause"} = S3Vault.get(Scope.new(ctx.network), ref)
  end

  test "AD10 ends with a failing status and the refs that failed", ctx do
    ref = on_disk(ctx.network, "broken")
    File.write!(Path.join([ctx.dir, ctx.network, ref <> ".json"]), "not json")

    output =
      capture_io(fn -> assert catch_exit(Release.copy_vault_to_s3()) == {:shutdown, 1} end)

    assert output =~ "failed: 1"
    assert output =~ ref
  end

  test "AD10 a deleted network is reported and not copied", ctx do
    on_disk(ctx.network, "of a network that goes")
    {:ok, _} = DeleteNetwork.run(%{actor: Tejente.Shared.Actor.system(), id: ctx.network})

    output = capture_io(fn -> assert :ok = Release.copy_vault_to_s3() end)

    assert output =~ "#{ctx.network}: deleted network"
    assert output =~ "copied: 0"
    assert S3Stub.objects(ctx.stub) == []
  end

  test "AD13 removes with confirmation, and fails without it or without S3", ctx do
    ref = on_disk(ctx.network, "to remove")
    path = Path.join([ctx.dir, ctx.network, ref <> ".bin"])
    capture_io(fn -> Release.copy_vault_to_s3() end)

    output =
      capture_io(fn -> assert catch_exit(Release.remove_local_vault()) == {:shutdown, 1} end)

    assert output =~ "confirm: true"

    output = capture_io(fn -> assert :ok = Release.remove_local_vault(dry_run: true) end)
    assert output =~ path
    assert File.exists?(path)

    output = capture_io(fn -> assert :ok = Release.remove_local_vault(confirm: true) end)
    assert output =~ "deleted: 2"
    refute File.exists?(path)

    Application.delete_env(:tejente_knowledge, S3Vault)

    output =
      capture_io(fn ->
        assert catch_exit(Release.remove_local_vault(confirm: true)) == {:shutdown, 1}
      end)

    assert output =~ "TEJENTE_VAULT_BACKEND"
  end

  test "AD13 a refusal names what stops it and deletes nothing", ctx do
    ref = on_disk(ctx.network, "never copied")

    output =
      capture_io(fn ->
        assert catch_exit(Release.remove_local_vault(confirm: true)) == {:shutdown, 1}
      end)

    assert output =~ ref
    assert output =~ "nothing was deleted"
    assert File.exists?(Path.join([ctx.dir, ctx.network, ref <> ".bin"]))
  end
end
