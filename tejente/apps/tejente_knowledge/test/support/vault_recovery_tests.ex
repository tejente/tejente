defmodule Tejente.Knowledge.Test.VaultRecoveryTests do
  @moduledoc """
  AD13: what a removal that stops half way leaves, and what the next copy and removal do with it. `use`d by
  `VaultMigrationCase`. The names of what is set aside are written by hand: the operator guide gives them.
  """

  defmacro __using__(_opts) do
    # the tests are one block each, shared by the stub and the real S3
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote unquote: false do
      import Tejente.Knowledge.Test.VaultRecoveryTests

      alias Tejente.Knowledge.Infrastructure.VaultMigration
      alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, S3}
      alias Tejente.Knowledge.Test.KilledRemoval

      # killed at each step of the deletion of one ref, then copy and removal again
      for {step, n} <- [set_aside: 1, set_aside: 2, unlinked: 1], object <- [:good, :damaged] do
        test "AD13 killed at #{step} #{n}, with the object #{object}, nothing needed is lost",
             ctx do
          id = deposit(ctx.disk, "the only copy")
          copy(ctx)
          ref = ref("the only copy")
          age_all(ctx)

          KilledRemoval.run(ctx.networks, ctx.dir, unquote(step), unquote(n))

          assert hidden(ctx) != []
          if unquote(object) == :damaged, do: :ok = S3.put(ctx.config, row(ref).object_key, "x")

          assert copy(ctx).removed == []

          case unquote(object) do
            :good ->
              assert {:ok, %{failed: []}} = remove(ctx)
              assert local_files(ctx) == []
              assert download(ctx.s3, id) == "the only copy"

            :damaged ->
              before = local_files(ctx)
              assert {:error, {:blocked, report}} = remove(ctx)
              assert refs(report.blocked) == [ref]
              assert local_files(ctx) == before

              # after a rename the pair is put back; after the first rm only the content is left, and its key
              # is that of the record of S3
              assert File.exists?(bin(ctx, ref)) or unquote(step) == :unlinked
          end
        end
      end

      for which <- [[:json], [:bin], [:json, :bin]] do
        test "AD13 puts back what was set aside: #{inspect(which)}", ctx do
          id = deposit(ctx.disk, "set aside")
          ref = ref("set aside")
          for kind <- unquote(which), do: set_aside(ctx, ref, kind)

          report = copy(ctx)

          assert refs(report.restored) == [ref]
          assert refs(report.copied) == [ref]
          assert hidden(ctx) == []
          assert download(ctx.s3, id) == "set aside"
        end
      end

      test "AD13 never puts back over a file that is there", ctx do
        deposit(ctx.disk, "written again")
        ref = ref("written again")
        old = File.read!(bin(ctx, ref))
        set_aside(ctx, ref, :bin)
        File.write!(bin(ctx, ref), "a newer file")

        copy(ctx)

        assert File.read!(bin(ctx, ref)) == "a newer file"
        assert [path] = hidden(ctx)
        assert File.read!(path) == old
      end

      test "AD13 a dry run puts nothing back", ctx do
        deposit(ctx.disk, "only looked at")
        copy(ctx)
        for kind <- [:json, :bin], do: set_aside(ctx, ref("only looked at"), kind)
        before = local_files(ctx)

        assert {:ok, report} = VaultMigration.remove_local(ctx.networks, dry_run: true)

        assert Enum.sort(report.deleted) == before
        assert local_files(ctx) == before
      end

      test "AD13 without hard links nothing is moved, and the hidden files are named", ctx do
        deposit(ctx.disk, "cannot be linked")
        ref = ref("cannot be linked")
        for kind <- [:json, :bin], do: set_aside(ctx, ref, kind)
        before = local_files(ctx)
        no_links = fn _, _ -> {:error, :enotsup} end

        assert [%{reason: reason}] = copy(ctx, link: no_links).failed
        for path <- before, do: assert(reason =~ Path.basename(path))

        assert {:error, {:blocked, report}} = remove(ctx, link: no_links)
        assert [%{ref: ^ref, reason: reason}] = report.blocked
        for path <- before, do: assert(reason =~ Path.basename(path))
        assert local_files(ctx) == before
      end

      test "AD13 what is set aside of a content in S3 is verified there before it is deleted",
           ctx do
        deposit(ctx.disk, "in S3, set aside")
        copy(ctx)
        ref = ref("in S3, set aside")
        for kind <- [:json, :bin], do: set_aside(ctx, ref, kind)
        :ok = S3.put(ctx.config, row(ref).object_key, "spoiled")
        before = local_files(ctx)
        no_links = fn _, _ -> {:error, :enotsup} end

        assert {:error, {:blocked, report}} = remove(ctx, link: no_links)
        assert [%{reason: reason}] = report.blocked
        assert reason =~ "not verified in S3" and reason =~ "aside-"
        assert local_files(ctx) == before
      end

      for kind <- [:json, :bin] do
        test "AD13 with only the #{kind} set aside and damaged, the message names it", ctx do
          deposit(ctx.disk, "half of a pair")
          ref = ref("half of a pair")
          path = set_aside(ctx, ref, unquote(kind))
          File.write!(path, "damaged")

          assert [%{reason: reason}] = copy(ctx).failed
          assert reason =~ Path.basename(path)

          assert {:error, {:blocked, report}} = remove(ctx)
          assert hd(report.blocked).reason =~ Path.basename(path)
          assert File.exists?(path)
        end
      end

      test "AD13 what is set aside of a retired content is not put back, and goes", ctx do
        id = deposit(ctx.disk, "retired and aside")
        copy(ctx)
        for kind <- [:json, :bin], do: set_aside(ctx, ref("retired and aside"), kind)
        retire(ctx.s3, id)
        age_all(ctx)

        assert copy(ctx).restored == []
        assert {:ok, %{failed: []}} = remove(ctx)
        assert local_files(ctx) == []
      end

      test "AD13 a content retired on S3 and stored again on disk, not yet recorded, is kept",
           ctx do
        id = deposit(ctx.disk, "stored again")
        copy(ctx)
        retire(ctx.s3, id)
        age_all(ctx)
        meta = %{name: "a", media_type: "text/plain", area: "projects", visibility: "area"}
        # what `ingest` and `propose` do before they commit their record
        {:ok, %{ref: ref}} = DiskVault.put(ctx.disk.scope, "stored again", meta)

        assert {:ok, report} = remove(ctx)

        assert refs(report.failed) == [ref]
        assert report.deleted == []
        assert DiskVault.get(ctx.disk.scope, ref).content == "stored again"
      end

      test "AD13 removes the temporary files under the names the disk vault gives them", ctx do
        deposit(ctx.disk, "with leftovers")
        copy(ctx)
        ref = ref("with leftovers")
        large = big(11)
        dir = network_dir(ctx)

        # the name of a real write under way, taken while it writes
        write = fn io, data ->
          send(self(), {:names, File.ls!(dir)})
          :file.write(io, data)
        end

        config = Application.fetch_env!(:tejente_knowledge, DiskVault)
        Application.put_env(:tejente_knowledge, DiskVault, Keyword.put(config, :write, write))
        meta = %{name: "a", media_type: "text/plain", area: "projects", visibility: "area"}
        {:ok, _} = DiskVault.put_stream(ctx.disk.scope, [large], meta, sha(large))
        Application.put_env(:tejente_knowledge, DiskVault, config)

        assert_received {:names, names}
        assert [stream] = Enum.filter(names, &String.ends_with?(&1, ".tmp"))

        leftovers = [
          String.replace(
            stream,
            Base.encode16(:crypto.hash(:sha256, large), case: :lower),
            String.replace_prefix(ref, "vault_", "")
          ),
          DiskVault.temporary_name(ref <> ".json"),
          DiskVault.temporary_name(ref <> ".bin")
        ]

        for name <- leftovers, do: File.write!(Path.join(dir, name), "may hold a key")
        DiskVault.shred(ctx.disk.scope, ref(large))
        age_all(ctx)

        assert {:ok, %{failed: []}} = remove(ctx)
        assert local_files(ctx) == []
      end

      test "AD13 a ref that is kept stays the disk's", ctx do
        deposit(ctx.disk, "kept after all")
        copy(ctx)
        ref = ref("kept after all")
        record = File.read!(json(ctx, ref))

        step = fn
          :planned, _ -> File.write!(json(ctx, ref), record <> " ")
          _, _ -> :ok
        end

        assert {:ok, %{deleted: [], failed: [_]}} = remove(ctx, on_step: step)
        assert row(ref).origin == "disk"
      end

      test "AD13 a file put back after being set aside never replaces a newer one", ctx do
        deposit(ctx.disk, "rewritten while set aside")
        copy(ctx)
        ref = ref("rewritten while set aside")

        step = fn
          :moved, _ -> File.write!(json(ctx, ref), "the newer record")
          _, _ -> :ok
        end

        no_links = fn _, _ -> {:error, :enotsup} end

        assert {:ok, report} = remove(ctx, on_step: step, link: no_links)

        assert [%{reason: reason}] = report.failed
        assert File.read!(json(ctx, ref)) == "the newer record"
        assert [_, _] = hidden(ctx)
        for path <- hidden(ctx), do: assert(reason =~ Path.basename(path))
      end
    end
  end

  alias Tejente.Knowledge.Infrastructure.VaultMigration
  alias Tejente.Knowledge.Test.VaultMigrationCase, as: Case

  def remove(ctx, opts \\ []),
    do: VaultMigration.remove_local(ctx.networks, [confirm: true] ++ opts)

  @doc "Renames a file of a ref as the removal does before it deletes it, and answers the new path."
  def set_aside(ctx, ref, kind) do
    path = if kind == :json, do: Case.json(ctx, ref), else: Case.bin(ctx, ref)
    aside = Path.join(Path.dirname(path), "." <> Path.basename(path) <> ".aside-0a1b2c3d4e5f")
    File.rename!(path, aside)
    aside
  end

  def hidden(ctx),
    do: Enum.filter(Case.local_files(ctx), &String.starts_with?(Path.basename(&1), "."))
end
