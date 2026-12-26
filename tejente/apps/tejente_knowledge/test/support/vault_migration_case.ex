defmodule Tejente.Knowledge.Test.VaultMigrationCase do
  @moduledoc """
  AD10-AD13: the copy of a disk vault to S3 and the removal of the local copy, written once: a module `use`s
  it and says with `s3_config/0` which S3 it runs against (the stub or a real server). The disk vault is a
  new temporary directory of each test, never one of the machine.
  """

  defmacro __using__(_opts) do
    quote do
      import Tejente.Knowledge.Test.Fixture, only: [req: 0]
      import Tejente.Knowledge.Test.VaultMigrationCase

      setup do: Tejente.Knowledge.Test.VaultMigrationCase.setup_world(s3_config())

      use Tejente.Knowledge.Test.VaultMigrationCase.CopyTests
      use Tejente.Knowledge.Test.VaultMigrationCase.ReconciliationTests
      use Tejente.Knowledge.Test.VaultMigrationCase.RemovalTests
      use Tejente.Knowledge.Test.VaultRecoveryTests
    end
  end

  import ExUnit.Assertions

  alias Tejente.Knowledge.Documents.Application.{
    CompleteUpload,
    Deposit,
    GetDocument,
    RetireDocument
  }

  alias Tejente.Knowledge.Infrastructure.VaultMigration

  alias Tejente.Knowledge.Shared.Infrastructure.{
    DiskVault,
    NetworkStatusSubscriber,
    Repo,
    S3,
    S3Vault
  }

  alias Tejente.Knowledge.Test.{Postgres, S3Server}
  alias Tejente.NetworksContracts.NetworkDeleted

  @part 700_000

  def setup_world(config) do
    {:ok, _} = Application.ensure_all_started(:inets)
    S3Server.configure!(config)

    # random: `unique_integer` repeats from one run to the next, and would find what an interrupted one left
    name = "migration-" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
    dir = Path.join(System.tmp_dir!(), name)
    File.mkdir!(dir)
    Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: :binary.copy(<<9>>, 32))
    ExUnit.Callbacks.on_exit(fn -> remove_dir(dir) end)

    w = Postgres.world()

    %{
      config: config,
      dir: dir,
      networks: %{"acme" => :active},
      disk: %{w.d | vault: DiskVault},
      s3: %{w.d | vault: S3Vault}
    }
  end

  defp remove_dir(dir) do
    _ = System.cmd("chmod", ["-R", "u+rwx", dir])
    File.rm_rf!(dir)
  end

  def sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
  def ref(bytes), do: "vault_" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

  @doc "A document kept whole (the single-block format)."
  def deposit(d, content, extra \\ %{}) do
    cmd =
      Map.merge(
        %{request_id: unique(), area: "projects", title: "T " <> unique(), text: content},
        extra
      )

    {:ok, %{document_id: id}} = Deposit.run(d, "pedro", cmd, %{key: "muse"})
    id
  end

  @doc "A document sent in parts (the blocks format)."
  def deposit_parts(d, content) do
    upload = "u" <> Base.url_encode64(:crypto.strong_rand_bytes(24))
    size = byte_size(content)
    count = CompleteUpload.parts(size, @part)

    for n <- 1..count do
      part = binary_part(content, (n - 1) * @part, CompleteUpload.part_size(size, @part, n))
      {:ok, handle} = d.vault.stage_open(d.scope, upload, n)
      {:ok, handle} = d.vault.stage_write(handle, part)
      {:ok, _} = d.vault.stage_close(handle)
    end

    cmd = %{
      request_id: unique(),
      upload: upload,
      area: "projects",
      title: "Big " <> unique(),
      name: "big.bin",
      media_type: "application/octet-stream",
      size: size,
      sha256: sha(content),
      part_size: @part
    }

    {:ok, %{document_id: id}} = CompleteUpload.run(d, "pedro", cmd, %{key: "muse"})
    id
  end

  def big(seed \\ 1), do: :binary.copy(<<seed, "the secret clause of the contract. ">>, 60_000)

  def retire(d, id),
    do: {:ok, _} = RetireDocument.run(d, "pedro", %{request_id: unique(), document_id: id})

  @doc "The start of the delete, before its purge has run."
  def record_deleted(d), do: :ok = d.network_status.record(d.scope, :deleted)

  @doc "The real delete: the status, then the purge of the rows and of the files."
  def delete_network(d) do
    :ok =
      NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: d.scope.network_id}, d)
  end

  def download(d, id) do
    {:ok, got} =
      GetDocument.run(d, "pedro", %{document_id: id}, %{key: "claude", content: :stream})

    Enum.join(got.stream)
  end

  defp unique, do: "vm-#{System.unique_integer([:positive, :monotonic])}"

  def copy(ctx, opts \\ []) do
    {:ok, report} = VaultMigration.copy(ctx.networks, opts)
    report
  end

  def refs(entries), do: entries |> Enum.map(& &1.ref) |> Enum.sort()

  def network_dir(ctx, network \\ "acme"), do: Path.join(ctx.dir, network)
  def bin(ctx, ref), do: Path.join(network_dir(ctx), ref <> ".bin")
  def json(ctx, ref), do: Path.join(network_dir(ctx), ref <> ".json")

  def local_files(ctx) do
    ctx.dir
    |> Path.join("**")
    |> Path.wildcard(match_dot: true)
    |> Enum.filter(&File.regular?/1)
    |> Enum.sort()
  end

  def row(ref, network \\ "acme") do
    %{rows: rows} =
      Repo.query!(
        "SELECT object_key, wrapped_key, origin, retain_until, format FROM knowledge.vault_files " <>
          "WHERE network_id = $1 AND ref = $2",
        [network, ref]
      )

    case rows do
      [[object_key, wrapped, origin, retain_until, format]] ->
        %{
          object_key: object_key,
          wrapped_key: wrapped,
          origin: origin,
          retain_until: retain_until,
          format: format
        }

      [] ->
        nil
    end
  end

  def marked?(ref) do
    %{rows: rows} =
      Repo.query!("SELECT ref FROM knowledge.vault_shredded WHERE ref = $1", [ref])

    rows != []
  end

  def file_rows do
    %{rows: [[count]]} = Repo.query!("SELECT count(*) FROM knowledge.vault_files", [])
    count
  end

  @doc "What the bucket holds once everything queued has been removed, whatever its time."
  def settled_objects(ctx) do
    :ok = S3Vault.remove_pending(DateTime.add(DateTime.utc_now(), 86_400 * 2))
    {:ok, keys} = S3.list(ctx.config, ctx.config.prefix)
    Enum.sort(keys)
  end

  def object(ctx, key) do
    {:ok, _, _, body} = S3.get(ctx.config, key)
    body
  end

  @doc "What `fun` answers in a process of its own, with a connection of its own."
  def elsewhere(fun) do
    parent = self()
    {_, monitor} = spawn_monitor(fn -> send(parent, {:answer, self(), fun.()}) end)

    receive do
      {:answer, _, answer} ->
        Process.demonitor(monitor, [:flush])
        answer

      {:DOWN, ^monitor, _, _, reason} ->
        flunk("it died: #{inspect(reason)}")
    after
      30_000 -> flunk("it did not answer")
    end
  end

  @doc "Makes `path` two hours old: what was just written is not removed."
  def age(path), do: File.touch!(path, System.os_time(:second) - 7200)

  def age_all(ctx), do: Enum.each(local_files(ctx), &age/1)

  def assert_downloads(ctx, documents) do
    for {id, content} <- documents, do: assert(download(ctx.s3, id) == content)
  end
end

defmodule Tejente.Knowledge.Test.VaultMigrationCase.CopyTests do
  @moduledoc false

  defmacro __using__(_opts) do
    # the tests are one block each, shared by the stub and the real S3
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote do
      alias Tejente.Knowledge.Infrastructure.VaultMigration
      alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, S3, S3Vault}

      test "AD10 copies both formats as they are, and every document downloads from S3", ctx do
        large = big()
        small = deposit(ctx.disk, "a small contract")
        parts = deposit_parts(ctx.disk, large)

        report = copy(ctx)

        assert refs(report.copied) == Enum.sort([ref("a small contract"), ref(large)])
        assert report.failed == []
        assert_downloads(ctx, [{small, "a small contract"}, {parts, large}])

        for content <- ["a small contract", large] do
          ref = ref(content)
          row = row(ref)
          assert row.origin == "disk"
          # ciphertext and wrapped key, byte for byte
          assert object(ctx, row.object_key) == File.read!(bin(ctx, ref))
          record = JSON.decode!(File.read!(json(ctx, ref)))
          assert row.wrapped_key == Base.decode64!(record["key"])
          assert row.format == record["format"]
          # the disk is left as it was
          assert DiskVault.exists?(ctx.disk.scope, ref)
        end
      end

      test "AD10 keeps the meta and never shortens the retention", ctx do
        later = ~U[2040-01-01 00:00:00Z]
        meta = %{name: "a.txt", media_type: "text/plain", area: "projects", visibility: "area"}

        {:ok, %{ref: ref}} =
          DiskVault.put(ctx.disk.scope, "kept long", Map.put(meta, :retain_until, later))

        copy(ctx)
        assert DateTime.compare(row(ref).retain_until, later) == :eq
        assert %{meta: kept} = S3Vault.open(ctx.s3.scope, ref)
        assert kept.name == "a.txt" and kept.area == "projects" and kept.visibility == "area"

        longer = ~U[2050-01-01 00:00:00Z]

        {:ok, _} =
          DiskVault.put(ctx.disk.scope, "kept long", Map.put(meta, :retain_until, longer))

        report = copy(ctx)
        assert refs(report.already) == [ref]
        assert DateTime.compare(row(ref).retain_until, longer) == :eq
      end

      test "AD10 a copy interrupted before recording ends complete when run again, without duplicates",
           ctx do
        documents =
          for content <- ["one", "two", "three"], do: {deposit(ctx.disk, content), content}

        counter = :counters.new(1, [])

        stop = fn
          :verified, _ ->
            :counters.add(counter, 1, 1)
            if :counters.get(counter, 1) == 2, do: throw(:interrupted)

          _, _ ->
            :ok
        end

        assert :interrupted == catch_throw(VaultMigration.copy(ctx.networks, on_step: stop))
        assert file_rows() == 1

        report = copy(ctx)
        assert length(report.copied) == 2
        assert length(report.already) == 1
        assert file_rows() == 3
        assert length(settled_objects(ctx)) == 3
        assert_downloads(ctx, documents)
      end

      test "AD10 a copy killed in the middle releases its place and leaves no orphan", ctx do
        deposit(ctx.disk, "killed")
        parent = self()

        hang = fn
          :uploaded, _ ->
            send(parent, :uploaded)
            Process.sleep(:infinity)

          _, _ ->
            :ok
        end

        {pid, monitor} = spawn_monitor(fn -> VaultMigration.copy(ctx.networks, on_step: hang) end)
        assert_receive :uploaded, 10_000
        Process.exit(pid, :kill)
        assert_receive {:DOWN, ^monitor, _, _, _}, 10_000
        assert file_rows() == 0

        report = retried(fn -> VaultMigration.copy(ctx.networks, []) end)
        assert length(report.copied) == 1
        assert [_] = settled_objects(ctx)
      end

      test "AD10 a corrupt local file is reported and the rest is copied", ctx do
        documents = [{deposit(ctx.disk, "good"), "good"}]
        deposit(ctx.disk, "to be broken")
        path = bin(ctx, ref("to be broken"))
        <<head::binary-size(30), byte, rest::binary>> = File.read!(path)
        File.write!(path, head <> <<Bitwise.bxor(byte, 1)>> <> rest)

        report = copy(ctx)

        assert [%{network: "acme", ref: failed, reason: reason}] = report.failed
        assert failed == ref("to be broken")
        assert is_binary(reason)
        assert refs(report.copied) == [ref("good")]
        assert row(ref("to be broken")) == nil
        assert length(settled_objects(ctx)) == 1
        assert_downloads(ctx, documents)
      end

      test "AD10 a corrupt or truncated file in blocks, a broken record and a missing content fail",
           ctx do
        large = big(2)
        deposit_parts(ctx.disk, large)
        File.write!(bin(ctx, ref(large)), binary_part(File.read!(bin(ctx, ref(large))), 0, 1000))
        deposit(ctx.disk, "record")
        File.write!(json(ctx, ref("record")), "not json")
        deposit(ctx.disk, "content")
        File.rm!(bin(ctx, ref("content")))

        report = copy(ctx)

        assert refs(report.failed) == Enum.sort([ref(large), ref("record"), ref("content")])
        assert file_rows() == 0
        assert settled_objects(ctx) == []
      end

      test "AD10 records nothing when what the bucket holds does not open", ctx do
        deposit(ctx.disk, "read back")

        spoil = fn
          :uploaded, %{object_key: key} -> :ok = S3.put(ctx.config, key, "not what was sent")
          _, _ -> :ok
        end

        report = copy(ctx, on_step: spoil)

        assert [_] = report.failed
        assert file_rows() == 0
        assert settled_objects(ctx) == []
      end

      test "AD10 copies suspended networks, and reports deleted and unknown ones without copying them",
           ctx do
        for network <- ["paused", "gone", "stray"] do
          scope = %{ctx.disk.scope | network_id: network}

          {:ok, _} =
            DiskVault.put(scope, "of " <> network, %{
              name: "a",
              media_type: "text/plain",
              area: "projects",
              visibility: "area"
            })
        end

        networks = %{"acme" => :active, "paused" => :suspended, "gone" => :deleted}
        {:ok, report} = VaultMigration.copy(networks, [])

        assert refs(report.copied) == [ref("of paused")]
        assert report.failed == []

        assert Enum.sort_by(report.left, & &1.network) == [
                 %{network: "gone", reason: :deleted},
                 %{network: "stray", reason: :unknown}
               ]

        assert row(ref("of gone"), "gone") == nil
        assert row(ref("of stray"), "stray") == nil
      end

      test "AD10 a network the knowledge context knows as deleted is not copied", ctx do
        deposit(ctx.disk, "deleted since")

        :ok =
          Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus.record(
            ctx.disk.scope,
            :deleted
          )

        report = copy(ctx)

        assert report.left == [%{network: "acme", reason: :deleted}]
        assert file_rows() == 0
      end

      test "AD10 parts of unfinished uploads are not copied", ctx do
        {:ok, handle} = DiskVault.stage_open(ctx.disk.scope, String.duplicate("u", 30), 1)
        {:ok, handle} = DiskVault.stage_write(handle, "half a file")
        {:ok, _} = DiskVault.stage_close(handle)

        report = copy(ctx)

        assert report.copied == [] and report.failed == []
        assert report.unfinished_parts == 1
        assert settled_objects(ctx) == []
      end

      test "AD10 a second copy at the same time refuses", ctx do
        deposit(ctx.disk, "once")

        second = fn
          :verified, _ ->
            assert elsewhere(fn -> VaultMigration.copy(ctx.networks, []) end) == {:error, :busy}

          _, _ ->
            :ok
        end

        report = copy(ctx, on_step: second)
        assert length(report.copied) == 1
      end

      test "AD10 refuses without a vault directory it can read, and without S3", ctx do
        assert {:error, {:vault_dir, :enoent}} =
                 VaultMigration.copy(ctx.networks, dir: Path.join(ctx.dir, "nowhere"))

        assert {:error, {:vault_dir, :not_set}} = VaultMigration.copy(ctx.networks, dir: nil)

        previous = Application.fetch_env!(:tejente_knowledge, S3Vault)
        Application.delete_env(:tejente_knowledge, S3Vault)
        assert {:error, :no_s3} = VaultMigration.copy(ctx.networks, [])
        Application.put_env(:tejente_knowledge, S3Vault, previous)
      end

      # -- shredded in S3 mode (AD11) ----------------------------------------------------

      test "AD11 what was shredded in S3 mode stays unreadable when the copy runs again", ctx do
        id = deposit(ctx.disk, "to retire")
        copy(ctx)
        {:ok, _} = retired = retire(ctx.s3, id)
        assert retired
        assert row(ref("to retire")) == nil
        assert marked?(ref("to retire"))
        # the local copy is still there, with its key
        assert DiskVault.exists?(ctx.disk.scope, ref("to retire"))

        report = copy(ctx)

        assert refs(report.shredded) == [ref("to retire")]
        assert row(ref("to retire")) == nil
        assert S3Vault.open(ctx.s3.scope, ref("to retire")) == nil
        assert settled_objects(ctx) == []
      end

      test "AD11 what was retired in S3 mode before it was ever copied is not copied", ctx do
        id = deposit(ctx.disk, "never copied")
        retire(ctx.s3, id)

        report = copy(ctx)

        assert report.copied == []
        assert refs(report.shredded) == [ref("never copied")]
      end

      test "AD11 what was retired before marks existed is not brought back", ctx do
        id = deposit(ctx.disk, "old retirement")
        retire(ctx.s3, id)

        Tejente.Knowledge.Shared.Infrastructure.Repo.query!(
          "DELETE FROM knowledge.vault_shredded",
          []
        )

        report = copy(ctx)

        assert report.copied == []
        assert refs(report.shredded) == [ref("old retirement")]
      end

      test "AD11 the same content deposited again clears the mark", ctx do
        id = deposit(ctx.disk, "comes back")
        retire(ctx.s3, id)
        assert marked?(ref("comes back"))

        again = deposit(ctx.s3, "comes back")

        refute marked?(ref("comes back"))
        assert download(ctx.s3, again) == "comes back"
        assert row(ref("comes back")).origin == nil
      end

      test "AD11 a mark left behind never hides content a document holds", ctx do
        id = deposit(ctx.disk, "back on disk")
        retire(ctx.s3, id)
        # back to disk: the disk vault knows nothing of marks
        again = deposit(ctx.disk, "back on disk")
        assert marked?(ref("back on disk"))

        report = copy(ctx)

        assert refs(report.copied) == [ref("back on disk")]
        refute marked?(ref("back on disk"))
        assert download(ctx.s3, again) == "back on disk"
      end

      test "AD11 a shred that rolls back leaves no mark", ctx do
        deposit(ctx.disk, "rolled back")
        copy(ctx)

        catch_throw(
          Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork.in_areas(
            ctx.s3.scope,
            [],
            fn _ ->
              :ok = S3Vault.shred(ctx.s3.scope, ref("rolled back"))
              throw(:undo)
            end
          )
        )

        assert row(ref("rolled back"))
        refute marked?(ref("rolled back"))
      end

      test "AD11 a content retired while it is being copied is not recorded", ctx do
        id = deposit(ctx.disk, "retired meanwhile")

        meanwhile = fn
          :verified, _ -> elsewhere(fn -> retire(ctx.disk, id) end)
          _, _ -> :ok
        end

        report = copy(ctx, on_step: meanwhile)

        assert report.copied == [] and report.failed == []
        assert refs(report.shredded) == [ref("retired meanwhile")]
        assert file_rows() == 0
        assert settled_objects(ctx) == []
      end

      test "AD11 a content retired in S3 mode while it is being copied is not recorded", ctx do
        id = deposit(ctx.disk, "retired on s3 meanwhile")

        meanwhile = fn
          :verified, _ -> elsewhere(fn -> retire(ctx.s3, id) end)
          _, _ -> :ok
        end

        report = copy(ctx, on_step: meanwhile)

        assert report.copied == []
        assert file_rows() == 0
        assert settled_objects(ctx) == []
      end

      test "TN13 a network deleted while it is being copied is not a failure and leaves nothing",
           ctx do
        deposit(ctx.disk, "deleted meanwhile")

        meanwhile = fn
          :verified, _ -> elsewhere(fn -> delete_network(ctx.s3) end)
          _, _ -> :ok
        end

        report = copy(ctx, on_step: meanwhile)

        assert report.copied == [] and report.failed == []
        assert file_rows() == 0
        assert settled_objects(ctx) == []
      end

      defp retried(fun, attempts \\ 50) do
        case fun.() do
          {:ok, report} ->
            report

          {:error, :busy} when attempts > 0 ->
            Process.sleep(100)
            retried(fun, attempts - 1)
        end
      end
    end
  end
end

defmodule Tejente.Knowledge.Test.VaultMigrationCase.ReconciliationTests do
  @moduledoc false

  defmacro __using__(_opts) do
    # the tests are one block each, shared by the stub and the real S3
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote do
      alias Tejente.Knowledge.Infrastructure.VaultMigration
      alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, S3, S3Vault}

      test "AD12 what was shredded on disk after a copy is gone from S3 after the next one",
           ctx do
        id = deposit(ctx.disk, "shredded on disk")
        kept = deposit(ctx.disk, "still kept")
        copy(ctx)
        retire(ctx.disk, id)
        refute DiskVault.exists?(ctx.disk.scope, ref("shredded on disk"))

        report = copy(ctx)

        assert refs(report.removed) == [ref("shredded on disk")]
        assert row(ref("shredded on disk")) == nil
        assert marked?(ref("shredded on disk"))
        assert [key] = settled_objects(ctx)
        assert key == row(ref("still kept")).object_key
        assert download(ctx.s3, kept) == "still kept"
      end

      test "AD12 never removes what was deposited directly in S3", ctx do
        id = deposit(ctx.s3, "born in s3")
        File.mkdir_p!(network_dir(ctx))

        report = copy(ctx)

        assert report.removed == []
        assert download(ctx.s3, id) == "born in s3"
      end

      test "AD12 the same content deposited in S3 mode is no longer the disk's to remove", ctx do
        id = deposit(ctx.disk, "owned by s3 now")
        copy(ctx)
        other = deposit(ctx.s3, "owned by s3 now", %{area: "regulations"})
        assert row(ref("owned by s3 now")).origin == nil
        retire(ctx.disk, id)

        report = copy(ctx)

        assert report.removed == []
        assert row(ref("owned by s3 now"))
      end

      test "AD12 the same content sent in parts to S3 takes it from the disk too", ctx do
        large = big(4)
        id = deposit_parts(ctx.disk, large)
        copy(ctx)
        deposit_parts(ctx.s3, large)
        assert row(ref(large)).origin == nil
        retire(ctx.disk, id)

        assert copy(ctx).removed == []
        assert row(ref(large))
      end

      test "AD12 a file that is gone while a document holds it is left in S3 and reported", ctx do
        id = deposit(ctx.disk, "lost by accident")
        copy(ctx)
        File.rm!(json(ctx, ref("lost by accident")))
        File.rm!(bin(ctx, ref("lost by accident")))

        report = copy(ctx)

        assert report.removed == []
        assert refs(report.missing) == [ref("lost by accident")]
        assert download(ctx.s3, id) == "lost by accident"
      end

      test "AD12 an empty or missing network folder is never read as everything shredded", ctx do
        id = deposit(ctx.disk, "behind a mount")
        copy(ctx)
        retire(ctx.disk, id)
        File.rm_rf!(network_dir(ctx))

        report = copy(ctx)

        assert report.removed == []
        assert [%{network: "acme", ref: nil}] = report.failed
        assert row(ref("behind a mount"))
      end

      test "AD12 a folder that cannot be read removes nothing from S3", ctx do
        id = deposit(ctx.disk, "unreadable folder")
        copy(ctx)
        retire(ctx.disk, id)
        File.chmod!(network_dir(ctx), 0o000)
        on_exit(fn -> File.chmod(network_dir(ctx), 0o700) end)

        report = copy(ctx)

        assert report.removed == []
        assert [%{network: "acme", ref: nil}] = report.failed
        assert row(ref("unreadable folder"))
      end

      test "AD12 an empty directory of another place removes nothing a document holds", ctx do
        id = deposit(ctx.disk, "other directory")
        copy(ctx)
        other = Path.join(ctx.dir, "other")
        File.mkdir_p!(Path.join(other, "acme"))

        {:ok, report} = VaultMigration.copy(ctx.networks, dir: other)

        assert report.removed == []
        assert refs(report.missing) == [ref("other directory")]
        assert download(ctx.s3, id) == "other directory"
      end
    end
  end
end

defmodule Tejente.Knowledge.Test.VaultMigrationCase.RemovalTests do
  @moduledoc false

  defmacro __using__(_opts) do
    # the tests are one block each, shared by the stub and the real S3
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote do
      alias Tejente.Knowledge.Infrastructure.VaultMigration
      alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, Repo, S3, S3Vault}

      test "AD13 removes the local copy once every file is in S3, and can be run again", ctx do
        large = big(3)
        small = deposit(ctx.disk, "leaves the disk")
        parts = deposit_parts(ctx.disk, large)
        copy(ctx)

        assert {:ok, report} = VaultMigration.remove_local(ctx.networks, confirm: true)

        assert length(report.deleted) == 4
        assert local_files(ctx) == []
        assert File.dir?(ctx.dir)
        assert_downloads(ctx, [{small, "leaves the disk"}, {parts, large}])
        assert row(ref(large)).origin == nil

        assert {:ok, %{deleted: []}} = VaultMigration.remove_local(ctx.networks, confirm: true)
        # the copy that follows takes nothing from S3
        report = copy(ctx)
        assert report.removed == [] and report.missing == []
        assert_downloads(ctx, [{small, "leaves the disk"}, {parts, large}])
      end

      test "AD13 a longer retention of the local record is kept by S3 before it is removed",
           ctx do
        meta = %{name: "a", media_type: "text/plain", area: "projects", visibility: "area"}

        {:ok, %{ref: ref}} =
          DiskVault.put(ctx.disk.scope, "kept longer", Map.put(meta, :retain_until, nil))

        copy(ctx)
        later = ~U[2045-01-01 00:00:00Z]

        {:ok, _} =
          DiskVault.put(ctx.disk.scope, "kept longer", Map.put(meta, :retain_until, later))

        assert {:ok, _} = VaultMigration.remove_local(ctx.networks, confirm: true)

        assert DateTime.compare(row(ref).retain_until, later) == :eq
      end

      test "AD13 refuses without confirmation, and without S3", ctx do
        deposit(ctx.disk, "needs a yes")
        copy(ctx)
        before = local_files(ctx)

        assert {:error, :not_confirmed} = VaultMigration.remove_local(ctx.networks, [])

        assert {:error, :not_confirmed} =
                 VaultMigration.remove_local(ctx.networks, confirm: "yes")

        previous = Application.fetch_env!(:tejente_knowledge, S3Vault)
        Application.delete_env(:tejente_knowledge, S3Vault)
        assert {:error, :no_s3} = VaultMigration.remove_local(ctx.networks, confirm: true)
        Application.put_env(:tejente_knowledge, S3Vault, previous)

        assert local_files(ctx) == before
      end

      test "AD13 a dry run lists what it would delete and deletes nothing", ctx do
        deposit(ctx.disk, "only listed")
        copy(ctx)
        before = local_files(ctx)

        assert {:ok, report} = VaultMigration.remove_local(ctx.networks, dry_run: true)

        assert Enum.sort(report.deleted) == before
        assert local_files(ctx) == before
        assert row(ref("only listed")).origin == "disk"
      end

      test "AD13 with a file that is not in S3 deletes nothing at all", ctx do
        deposit(ctx.disk, "copied")
        copy(ctx)
        deposit(ctx.disk, "deposited after the copy")
        before = local_files(ctx)

        assert {:error, {:blocked, report}} =
                 VaultMigration.remove_local(ctx.networks, confirm: true)

        assert refs(report.blocked) == [ref("deposited after the copy")]
        assert local_files(ctx) == before
      end

      test "AD13 verifies in S3 at that moment, not by the record", ctx do
        deposit(ctx.disk, "spoiled in the bucket")
        deposit(ctx.disk, "fine")
        copy(ctx)
        :ok = S3.put(ctx.config, row(ref("spoiled in the bucket")).object_key, "spoiled")
        before = local_files(ctx)

        assert {:error, {:blocked, report}} =
                 VaultMigration.remove_local(ctx.networks, confirm: true)

        assert refs(report.blocked) == [ref("spoiled in the bucket")]
        assert local_files(ctx) == before

        :ok = S3.delete(ctx.config, row(ref("spoiled in the bucket")).object_key)
        assert {:error, {:blocked, _}} = VaultMigration.remove_local(ctx.networks, confirm: true)
        assert local_files(ctx) == before
      end

      test "AD13 a file retired in S3 mode counts as shredded", ctx do
        id = deposit(ctx.disk, "retired after the switch")
        copy(ctx)
        retire(ctx.s3, id)
        age_all(ctx)

        assert {:ok, report} = VaultMigration.remove_local(ctx.networks, confirm: true)

        assert length(report.deleted) == 2
        assert local_files(ctx) == []
      end

      test "AD13 refuses while something shredded on disk is still in S3", ctx do
        id = deposit(ctx.disk, "pending removal")
        deposit(ctx.disk, "another")
        copy(ctx)
        retire(ctx.disk, id)
        before = local_files(ctx)

        assert {:error, {:blocked, report}} =
                 VaultMigration.remove_local(ctx.networks, confirm: true)

        assert refs(report.blocked) == [ref("pending removal")]
        assert local_files(ctx) == before

        copy(ctx)
        assert {:ok, _} = VaultMigration.remove_local(ctx.networks, confirm: true)
      end

      test "AD13 refuses while a copy runs", ctx do
        deposit(ctx.disk, "being copied")

        remove = fn
          :verified, _ ->
            assert elsewhere(fn ->
                     VaultMigration.remove_local(ctx.networks, confirm: true)
                   end) == {:error, :busy}

          _, _ ->
            :ok
        end

        copy(ctx, on_step: remove)
        assert [_, _] = local_files(ctx)
      end

      test "AD13 deletes only the files it knows, inside the folders of the networks", ctx do
        deposit(ctx.disk, "known")
        copy(ctx)

        outside = ctx.dir <> "-outside"
        File.mkdir_p!(outside)
        on_exit(fn -> File.rm_rf!(outside) end)
        File.write!(Path.join(outside, ref("elsewhere") <> ".bin"), "not ours")
        File.write!(Path.join(outside, "notes.txt"), "not ours")

        File.write!(Path.join(ctx.dir, "README"), "kept")
        File.write!(Path.join(ctx.dir, ref("at the root") <> ".bin"), "kept")
        File.write!(Path.join(network_dir(ctx), "notes.txt"), "kept")
        File.write!(Path.join(network_dir(ctx), "vault_short.bin"), "kept")
        File.ln_s!(outside, Path.join(ctx.dir, "linked"))
        File.ln_s!(outside, Path.join(network_dir(ctx), "shortcut"))
        {:ok, handle} = DiskVault.stage_open(ctx.disk.scope, String.duplicate("u", 30), 1)
        {:ok, handle} = DiskVault.stage_write(handle, "half a file")
        {:ok, _} = DiskVault.stage_close(handle)
        leftover = Path.join(network_dir(ctx), DiskVault.stream_temporary_name(ref("known")))
        File.write!(leftover, "leftover")
        age(leftover)

        networks = Map.put(ctx.networks, "linked", :active)

        # a folder of a live network that is a link is not followed, and stops the removal
        assert {:error, {:blocked, blocked}} =
                 VaultMigration.remove_local(networks, confirm: true)

        assert [%{network: "linked", ref: nil}] = blocked.blocked

        assert {:ok, report} = VaultMigration.remove_local(ctx.networks, confirm: true)

        assert Enum.sort(report.deleted) ==
                 Enum.sort([bin(ctx, ref("known")), json(ctx, ref("known")), leftover])

        assert File.read!(Path.join(outside, "notes.txt")) == "not ours"
        assert File.exists?(Path.join(outside, ref("elsewhere") <> ".bin"))
        assert File.exists?(Path.join(ctx.dir, "README"))
        assert File.exists?(Path.join(ctx.dir, ref("at the root") <> ".bin"))
        assert File.exists?(Path.join(network_dir(ctx), "notes.txt"))
        assert File.exists?(Path.join(network_dir(ctx), "vault_short.bin"))
        assert {:ok, %{type: :symlink}} = File.lstat(Path.join(network_dir(ctx), "shortcut"))
        assert DiskVault.stage_parts(ctx.disk.scope, String.duplicate("u", 30)) != %{}
        assert report.unfinished_parts == 1
      end

      test "AD13 a file of the vault that is a link stops the removal and the copy of it", ctx do
        deposit(ctx.disk, "linked record")
        copy(ctx)
        path = json(ctx, ref("linked record"))
        elsewhere = ctx.dir <> "-record"
        File.rename!(path, elsewhere)
        on_exit(fn -> File.rm(elsewhere) end)
        File.ln_s!(elsewhere, path)

        assert [_] = copy(ctx).failed

        assert {:error, {:blocked, _}} =
                 VaultMigration.remove_local(ctx.networks, confirm: true)

        assert File.exists?(elsewhere)
        assert File.exists?(bin(ctx, ref("linked record")))
      end

      test "AD13 leaves the folders of deleted and unknown networks, and says so", ctx do
        deposit(ctx.disk, "live one")
        copy(ctx)
        scope = %{ctx.disk.scope | network_id: "gone"}

        {:ok, _} =
          DiskVault.put(scope, "of a deleted network", %{
            name: "a",
            media_type: "text/plain",
            area: "projects",
            visibility: "area"
          })

        networks = Map.put(ctx.networks, "gone", :deleted)

        assert {:ok, report} = VaultMigration.remove_local(networks, confirm: true)

        assert report.left == [%{network: "gone", reason: :deleted}]
        assert DiskVault.exists?(scope, ref("of a deleted network"))
      end

      test "AD13 with folders and none of a known network, refuses and says so", ctx do
        deposit(ctx.disk, "of another database")
        before = local_files(ctx)

        for networks <- [%{}, %{"other" => :active}] do
          assert {:error, :unknown_folders} = VaultMigration.copy(networks)

          for how <- [[confirm: true], [dry_run: true]] do
            assert {:error, :unknown_folders} = VaultMigration.remove_local(networks, how)
          end
        end

        assert local_files(ctx) == before
        assert file_rows() == 0
      end

      test "AD13 a content without its key is removed only when nothing holds it", ctx do
        deposit(ctx.disk, "held without key")
        File.rm!(json(ctx, ref("held without key")))

        assert {:error, {:blocked, _}} =
                 VaultMigration.remove_local(ctx.networks, confirm: true)

        assert File.exists?(bin(ctx, ref("held without key")))

        File.rm!(bin(ctx, ref("held without key")))
        stray = bin(ctx, ref("stray"))
        File.write!(stray, "a shred that stopped half way")
        age(stray)

        assert {:ok, %{deleted: [^stray]}} =
                 VaultMigration.remove_local(ctx.networks, confirm: true)
      end

      test "AD13 a content without its key, and a temporary file, younger than an hour are kept",
           ctx do
        deposit(ctx.disk, "copied")
        copy(ctx)
        stray = bin(ctx, ref("being written"))
        File.write!(stray, "a write in progress")
        temp = Path.join(network_dir(ctx), DiskVault.temporary_name(ref("copied") <> ".json"))
        File.write!(temp, "a write in progress")

        assert {:ok, report} = VaultMigration.remove_local(ctx.networks, confirm: true)

        assert refs(report.failed) == Enum.sort([ref("being written"), ref("copied")])
        assert Enum.all?(report.failed, &(&1.reason =~ "hour"))
        assert local_files(ctx) == Enum.sort([stray, temp])

        age(stray)
        age(temp)

        assert {:ok, %{failed: []}} = VaultMigration.remove_local(ctx.networks, confirm: true)
        assert local_files(ctx) == []
      end

      test "AD13 a retired content deposited on disk during the removal is not lost", ctx do
        id = deposit(ctx.disk, "comes back")
        copy(ctx)
        retire(ctx.s3, id)
        age_all(ctx)

        step = fn
          :planned, _ -> Process.put(:again, elsewhere(fn -> deposit(ctx.disk, "comes back") end))
          _, _ -> :ok
        end

        assert {:ok, report} =
                 VaultMigration.remove_local(ctx.networks, confirm: true, on_step: step)

        assert [%{reason: reason}] = report.failed
        assert reason =~ "changed"
        assert report.deleted == []
        assert download(ctx.disk, Process.get(:again)) == "comes back"
      end

      test "AD13 a record that appears beside a content during the removal keeps both", ctx do
        deposit(ctx.disk, "record on its way")
        ref = ref("record on its way")
        record = File.read!(json(ctx, ref))
        File.rm!(json(ctx, ref))
        age(bin(ctx, ref))
        # nothing holds it: it is planned as the leftover of a shred
        Repo.query!("DELETE FROM knowledge.documents")
        Repo.query!("DELETE FROM knowledge.events")

        step = fn
          :planned, _ -> File.write!(json(ctx, ref), record)
          _, _ -> :ok
        end

        assert {:ok, report} =
                 VaultMigration.remove_local(ctx.networks, confirm: true, on_step: step)

        assert refs(report.failed) == [ref]
        assert local_files(ctx) == Enum.sort([bin(ctx, ref), json(ctx, ref)])
      end

      test "AD13 a record written between the last look and the unlink keeps the file", ctx do
        deposit(ctx.disk, "written at the last moment")
        copy(ctx)
        ref = ref("written at the last moment")
        record = File.read!(json(ctx, ref))

        step = fn
          :moved, _ -> File.write!(json(ctx, ref), record)
          _, _ -> :ok
        end

        assert {:ok, report} =
                 VaultMigration.remove_local(ctx.networks, confirm: true, on_step: step)

        assert refs(report.failed) == [ref]
        assert report.deleted == []
        assert File.read!(json(ctx, ref)) == record
        assert File.exists?(bin(ctx, ref))
        assert DiskVault.get(ctx.disk.scope, ref).content == "written at the last moment"
      end

      test "AD13 a retirement in S3 mode during the removal does not stop it", ctx do
        id = deposit(ctx.disk, "retired meanwhile")
        copy(ctx)
        age_all(ctx)

        step = fn
          :planned, _ -> elsewhere(fn -> retire(ctx.s3, id) end)
          _, _ -> :ok
        end

        assert {:ok, %{failed: []} = report} =
                 VaultMigration.remove_local(ctx.networks, confirm: true, on_step: step)

        assert length(report.deleted) == 2
        assert local_files(ctx) == []
      end

      test "TN13 a network deleted during the removal does not stop it", ctx do
        deposit(ctx.disk, "deleted meanwhile")
        copy(ctx)
        age_all(ctx)

        step = fn
          :planned, _ -> elsewhere(fn -> record_deleted(ctx.s3) end)
          _, _ -> :ok
        end

        assert {:ok, %{failed: []}} =
                 VaultMigration.remove_local(ctx.networks, confirm: true, on_step: step)

        assert local_files(ctx) == []
      end

      test "AD13 a file just written is kept when its content is retired during the removal",
           ctx do
        id = deposit(ctx.disk, "just written, then retired")
        copy(ctx)
        before = local_files(ctx)

        step = fn
          :planned, _ -> elsewhere(fn -> retire(ctx.s3, id) end)
          _, _ -> :ok
        end

        assert {:ok, %{deleted: []} = report} =
                 VaultMigration.remove_local(ctx.networks, confirm: true, on_step: step)

        assert [%{reason: reason}] = report.failed
        assert reason =~ "hour"
        assert local_files(ctx) == before
      end

      test "AD13 a deposit in S3 mode during the removal keeps the local copy of it", ctx do
        id = deposit(ctx.disk, "stored again on S3")
        copy(ctx)
        retire(ctx.s3, id)
        age_all(ctx)
        before = local_files(ctx)

        step = fn
          :planned, _ -> elsewhere(fn -> deposit(ctx.s3, "stored again on S3") end)
          _, _ -> :ok
        end

        assert {:ok, report} =
                 VaultMigration.remove_local(ctx.networks, confirm: true, on_step: step)

        assert refs(report.failed) == [ref("stored again on S3")]
        assert local_files(ctx) == before
      end

      test "AD13 a wrong TEJENTE_VAULT_KEY is told apart from a damaged object", ctx do
        deposit(ctx.disk, "sealed with the key")
        deposit(ctx.disk, "spoiled")
        copy(ctx)
        :ok = S3.put(ctx.config, row(ref("spoiled")).object_key, "spoiled")

        assert {:error, {:blocked, report}} =
                 VaultMigration.remove_local(ctx.networks, confirm: true)

        assert [%{reason: damaged}] = report.blocked
        assert damaged =~ "does not open with the content"

        Application.put_env(:tejente_knowledge, DiskVault,
          dir: ctx.dir,
          key: :binary.copy(<<1>>, 32)
        )

        assert {:error, {:blocked, report}} =
                 VaultMigration.remove_local(ctx.networks, confirm: true)

        assert Enum.map(report.blocked, & &1.reason) |> Enum.uniq() |> length() == 1
        assert hd(report.blocked).reason =~ "TEJENTE_VAULT_KEY"
      end

      test "AD1 storing a content again writes back the file its record has lost", ctx do
        meta = %{name: "a", media_type: "text/plain", area: "projects", visibility: "area"}
        scope = ctx.disk.scope
        {:ok, %{ref: ref}} = DiskVault.put(scope, "lost its file", meta)
        File.rm!(bin(ctx, ref))

        {:ok, _} = DiskVault.put(scope, "lost its file", meta)
        assert DiskVault.get(scope, ref).content == "lost its file"

        large = big(9)
        {:ok, %{ref: ref}} = DiskVault.put_stream(scope, [large], meta, sha(large))
        File.rm!(bin(ctx, ref))

        {:ok, _} = DiskVault.put_stream(scope, [large], meta, sha(large))
        assert %{stream: stream} = DiskVault.open(scope, ref)
        assert Enum.join(stream) == large

        # in one block over a record of blocks, and the reverse
        File.rm!(bin(ctx, ref))
        {:ok, _} = DiskVault.put(scope, large, meta)
        assert Enum.join(DiskVault.open(scope, ref).stream) == large
      end

      test "TN10 deleting a network removes its shredded marks", ctx do
        id = deposit(ctx.s3, "marked")
        retire(ctx.s3, id)
        assert marked?(ref("marked"))

        :ok = Tejente.Knowledge.Shared.Application.PurgeNetwork.run(ctx.s3)

        refute marked?(ref("marked"))
      end
    end
  end
end
