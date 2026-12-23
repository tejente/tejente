defmodule Tejente.Knowledge.S3VaultTest do
  # AD7, AD8: what is particular to the vault on S3, against the real server: what the bucket holds, the
  # records in Postgres, and the objects that are removed later.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Application.{Deps, PurgeNetwork}
  alias Tejente.Knowledge.Shared.Domain.Scope

  alias Tejente.Knowledge.Shared.Infrastructure.{
    DiskVault,
    EctoNetworkData,
    EctoUnitOfWork,
    Repo,
    S3,
    S3Vault,
    VaultSeal
  }

  alias Tejente.Knowledge.Test.{S3Server, VaultSuite}

  @moduletag :s3

  setup_all do
    S3Server.ready!(S3Server.config())
    :ok
  end

  setup do
    config = S3Server.config()
    S3Server.configure!(config)
    %{config: config, scope: Scope.new("acme"), other: Scope.new("globex")}
  end

  defp meta, do: VaultSuite.meta(%{})

  defp objects(config) do
    {:ok, keys} = S3.list(config, config.prefix <> "/")
    keys
  end

  defp record(network, ref) do
    %{rows: rows} =
      Repo.query!(
        "SELECT object_key, wrapped_key FROM knowledge.vault_files WHERE network_id = $1 AND ref = $2",
        [network, ref]
      )

    case rows do
      [[object_key, wrapped]] -> %{object_key: object_key, wrapped_key: wrapped}
      [] -> nil
    end
  end

  defp pending(network) do
    %{rows: rows} =
      Repo.query!("SELECT object_key FROM knowledge.vault_deletions WHERE network_id = $1", [
        network
      ])

    List.flatten(rows)
  end

  test "AD7 the bucket holds no plaintext and no key, whole or in parts", %{
    config: config,
    scope: scope
  } do
    text = String.duplicate("the secret clause of the contract. ", 40_000)
    big = text <> String.duplicate("z", 11 * 1_048_576)
    {:ok, small} = S3Vault.put(scope, text, meta())
    {:ok, large} = S3Vault.put_stream(scope, [big], meta(), VaultSuite.sha(big))

    for {ref, content} <- [{small.ref, text}, {large.ref, big}] do
      %{object_key: key, wrapped_key: wrapped} = record("acme", ref)
      {:ok, _, _, raw} = S3.get(config, key)

      network_key = VaultSeal.network_key(:binary.copy(<<9>>, 32), "acme")
      file_key = VaultSeal.open(wrapped, network_key, ref)

      refute raw =~ "secret clause"
      refute raw =~ binary_part(content, 0, 32)

      for secret <- [file_key, wrapped, network_key, :binary.copy(<<9>>, 32)],
          do: assert(:binary.match(raw, secret) == :nomatch)

      # nor does its name say what it holds
      refute key =~ String.replace_prefix(ref, "vault_", "")
      assert String.starts_with?(key, config.prefix <> "/acme/")
    end
  end

  test "AD8 after a shred the file does not open even with its object copied back", %{
    config: config,
    scope: scope
  } do
    {:ok, %{ref: ref}} = S3Vault.put(scope, "to be destroyed", meta())
    %{object_key: key} = record("acme", ref)
    {:ok, _, _, raw} = S3.get(config, key)

    :ok = S3Vault.shred(scope, ref)
    assert record("acme", ref) == nil
    assert pending("acme") == [key]

    :ok = S3Vault.remove_pending()
    assert objects(config) == []
    assert pending("acme") == []

    :ok = S3.put(config, key, raw)
    assert S3Vault.get(scope, ref) == nil
    assert S3Vault.open(scope, ref) == nil
    refute S3Vault.exists?(scope, ref)
  end

  test "AD8 a shred in a transaction that rolls back leaves the file readable", %{
    config: config,
    scope: scope
  } do
    {:ok, %{ref: ref}} = S3Vault.put(scope, "kept", meta())

    assert_raise RuntimeError, "the retirement failed", fn ->
      EctoUnitOfWork.in_areas(scope, ["_vault"], fn _tx ->
        :ok = S3Vault.shred(scope, ref)
        refute S3Vault.exists?(scope, ref)
        raise "the retirement failed"
      end)
    end

    assert pending("acme") == []
    :ok = S3Vault.remove_pending()
    assert [_] = objects(config)
    assert %{content: "kept"} = S3Vault.get(scope, ref)
  end

  test "AD8 a shred touches no object until the job runs", %{config: config, scope: scope} do
    {:ok, %{ref: ref}} = S3Vault.put(scope, "x", meta())
    EctoUnitOfWork.in_areas(scope, ["_vault"], fn _tx -> S3Vault.shred(scope, ref) end)
    assert [_] = objects(config)
    :ok = S3Vault.remove_pending()
    assert objects(config) == []
  end

  test "AD7 one network reads neither the records nor the objects of another", %{
    scope: scope,
    other: other
  } do
    {:ok, %{ref: ref}} = S3Vault.put(scope, "acme only", meta())
    {:ok, %{ref: ^ref}} = S3Vault.put(other, "acme only", meta())
    %{object_key: acme_key} = record("acme", ref)

    # Row level security, whatever the query says
    assert [["globex"]] =
             EctoUnitOfWork.in_areas(other, [], fn _tx ->
               Repo.query!("SELECT network_id FROM knowledge.vault_files").rows
             end)

    # the object of one network does not open with the record of the other
    Repo.query!("UPDATE knowledge.vault_files SET object_key = $1 WHERE network_id = 'globex'", [
      acme_key
    ])

    assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
      S3Vault.get(other, ref)
    end

    assert %{content: "acme only"} = S3Vault.get(scope, ref)
  end

  test "AD8 writers of the same content at once leave one record, and the job removes the rest",
       %{
         config: config,
         scope: scope
       } do
    content = String.duplicate("same ", 1000)
    big = :binary.copy(<<4>>, 11 * 1_048_576)

    for {put, kept} <- [
          {fn -> S3Vault.put(scope, content, meta()) end, content},
          {fn -> S3Vault.put_stream(scope, [big], meta(), VaultSuite.sha(big)) end, big}
        ] do
      results = 1..6 |> Task.async_stream(fn _ -> put.() end, timeout: 60_000) |> Enum.to_list()
      assert [{:ok, {:ok, %{ref: ref}}}] = Enum.uniq(results)

      %{rows: [[1]]} =
        Repo.query!("SELECT count(*) FROM knowledge.vault_files WHERE ref = $1", [ref])

      assert %{content: ^kept} = S3Vault.get(scope, ref)
    end

    :ok = S3Vault.remove_pending()

    %{rows: rows} = Repo.query!("SELECT object_key FROM knowledge.vault_files", [])
    assert Enum.sort(objects(config)) == rows |> List.flatten() |> Enum.sort()
    assert pending("acme") == []
  end

  test "AD8 an upload whose process died leaves nothing once its time is past", %{
    config: config,
    scope: scope
  } do
    # a process killed while it reads its source: parts are in the bucket, no record will ever be
    {pid, monitor} =
      spawn_monitor(fn ->
        source =
          Stream.concat(
            [:binary.copy(<<1>>, 11 * 1_048_576)],
            Stream.map([1], fn _ -> Process.exit(self(), :kill) end)
          )

        S3Vault.put_stream(scope, source, meta(), VaultSuite.sha("never"))
      end)

    assert_receive {:DOWN, ^monitor, :process, ^pid, :killed}, 60_000
    assert [key] = pending("acme")
    assert {:ok, [^key]} = S3.list_multipart(config, config.prefix <> "/")

    # not before its time
    :ok = S3Vault.remove_pending()
    assert [^key] = pending("acme")

    :ok = S3Vault.remove_pending(DateTime.add(DateTime.utc_now(), 2 * 86_400))
    assert pending("acme") == []
    assert {:ok, []} = S3.list_multipart(config, config.prefix <> "/")
    assert objects(config) == []
  end

  test "AD8 the job never removes an object a record points at", %{config: config, scope: scope} do
    {:ok, %{ref: ref}} = S3Vault.put(scope, "referenced", meta())
    %{object_key: key} = record("acme", ref)

    Repo.query!(
      "INSERT INTO knowledge.vault_deletions (network_id, object_key, state, not_before) " <>
        "VALUES ('acme', $1, 'delete', now() - interval '1 day')",
      [key]
    )

    :ok = S3Vault.remove_pending()
    assert [^key] = objects(config)
    assert %{content: "referenced"} = S3Vault.get(scope, ref)
  end

  test "AD8 purging a network removes its records, keys, objects and parts, and only its own", %{
    config: config,
    scope: scope,
    other: other
  } do
    {:ok, %{ref: ref}} = S3Vault.put(scope, "acme", meta())
    {:ok, %{ref: shredded}} = S3Vault.put(scope, "shredded before", meta())
    :ok = S3Vault.shred(scope, shredded)
    {:ok, %{ref: kept}} = S3Vault.put(other, "globex", meta())

    deps = %Deps{scope: scope, network_data: EctoNetworkData, vault: S3Vault}
    :ok = PurgeNetwork.run(deps)
    :ok = PurgeNetwork.run(deps)

    assert record("acme", ref) == nil
    :ok = S3Vault.remove_pending()
    assert pending("acme") == []
    assert [object] = objects(config)
    assert object =~ "/globex/"
    assert %{content: "globex"} = S3Vault.get(other, kept)
  end

  test "AD8 deleting the rows of a network queues its objects even with no vault configured", %{
    config: config,
    scope: scope
  } do
    {:ok, _} = S3Vault.put(scope, "acme", meta())
    :ok = PurgeNetwork.run(%Deps{scope: scope, network_data: EctoNetworkData})

    %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM knowledge.vault_files", [])
    :ok = S3Vault.remove_pending()
    assert objects(config) == []
  end

  test "AD9 an S3 vault keeps the parts of uploads in the bucket, sealed, and none in the local folder",
       %{config: config, scope: scope} do
    upload = "upload-abcdefghijklmnop"
    {:ok, handle} = S3Vault.stage_open(scope, upload, 1)
    {:ok, handle} = S3Vault.stage_write(handle, "a secret part")
    {:ok, _} = S3Vault.stage_close(handle)

    assert S3Vault.stage_parts(scope, upload) == %{1 => 13}
    assert S3Vault.stage_stream(scope, upload, 1) |> Enum.join() == "a secret part"
    assert DiskVault.stage_parts(scope, upload) == %{}

    assert [key] = objects(config)
    assert {:ok, _, _, sealed} = S3.get(config, key)
    refute sealed =~ "secret part"
  end
end
