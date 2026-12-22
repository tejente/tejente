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

  test "AD13 the heading says removed only when something was, and nothing failed", ctx do
    ref = on_disk(ctx.network, "told as it was")
    on_disk(ctx.network, "removed")
    capture_io(fn -> Release.copy_vault_to_s3() end)
    temp = Path.join([ctx.dir, ctx.network, DiskVault.temporary_name(ref <> ".json")])
    File.write!(temp, "a write under way")

    output =
      capture_io(fn ->
        assert catch_exit(Release.remove_local_vault(confirm: true)) == {:shutdown, 1}
      end)

    assert output =~ "Local copy of the vault removed in part"

    output =
      capture_io(fn ->
        assert catch_exit(Release.remove_local_vault(confirm: true)) == {:shutdown, 1}
      end)

    assert output =~ "Nothing was removed"
    refute output =~ "Local copy of the vault removed"

    File.rm!(temp)
    output = capture_io(fn -> assert :ok = Release.remove_local_vault(confirm: true) end)

    assert output =~ "Nothing to remove"
    refute output =~ "Local copy of the vault removed"
  end

  test "AD13 says what it put back", ctx do
    ref = on_disk(ctx.network, "set aside by a stopped removal")
    folder = Path.join(ctx.dir, ctx.network)

    for name <- [ref <> ".json", ref <> ".bin"],
        do:
          File.rename!(Path.join(folder, name), Path.join(folder, ".#{name}.aside-0a1b2c3d4e5f"))

    output = capture_io(fn -> assert :ok = Release.copy_vault_to_s3() end)

    assert output =~ "put back after a removal that stopped half way: 1"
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

  test "AD13 folders and no known network: both commands say so and fail", ctx do
    File.rm_rf!(Path.join(ctx.dir, ctx.network))
    on_disk("of-another-database", "not of this database")

    for command <- [
          &Release.copy_vault_to_s3/0,
          fn -> Release.remove_local_vault(confirm: true) end,
          fn -> Release.remove_local_vault(dry_run: true) end
        ] do
      output = capture_io(fn -> assert catch_exit(command.()) == {:shutdown, 1} end)

      assert output =~ "Nothing was done"
      assert output =~ "DATABASE_URL"
      refute output =~ "removed"
    end
  end

  test "AD10 says that what was recorded before is not read again", ctx do
    on_disk(ctx.network, "recorded before")
    capture_io(fn -> Release.copy_vault_to_s3() end)

    output = capture_io(fn -> assert :ok = Release.copy_vault_to_s3() end)

    assert output =~ "recorded by an earlier run, not read again: 1"
    assert output =~ "dry run of the removal reads them"
  end

  # `bin/tejente eval` starts no application: a VM of its own with the configuration and nothing started
  test "AD10 the copy runs in a VM where no application is started", ctx do
    later = ~U[2045-01-01 00:00:00Z]
    meta = Map.put(@meta, :retain_until, later)
    {:ok, %{ref: ref}} = DiskVault.put(Scope.new(ctx.network), "kept until later", meta)

    {:ok, peer, _} = :peer.start(%{connection: :standard_io, wait_boot: 60_000})
    on_exit(fn -> if Process.alive?(peer), do: :peer.stop(peer) end)
    :ok = :peer.call(peer, :code, :add_pathsa, [:code.get_path()])
    {:ok, _} = :peer.call(peer, :application, :ensure_all_started, [:elixir])
    :ok = :peer.call(peer, Application, :put_all_env, [environment(), [persistent: true]])

    assert :ok = :peer.call(peer, Release, :copy_vault_to_s3, [], 60_000)

    assert %{meta: %{retain_until: kept}} = S3Vault.get(Scope.new(ctx.network), ref)
    assert DateTime.compare(kept, later) == :eq
  end

  # the configuration of this VM, with pools of real connections
  defp environment do
    for {app, _, _} <- Application.loaded_applications(),
        app not in [:kernel, :stdlib, :mix, :ex_unit, :hex] do
      {app, Enum.map(Application.get_all_env(app), &real_pool/1)}
    end
  end

  defp real_pool({key, value}) do
    if Keyword.keyword?(value) and value[:pool] == Ecto.Adapters.SQL.Sandbox,
      do: {key, Keyword.merge(value, pool: DBConnection.ConnectionPool, pool_size: 2)},
      else: {key, value}
  end
end
