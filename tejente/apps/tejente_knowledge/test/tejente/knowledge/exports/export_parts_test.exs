defmodule Tejente.Knowledge.Exports.ExportPartsTest do
  # What of the export of a whole network needs no database (ADR-157).
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Exports.Application.{Lease, Sealed, Workspace}
  alias Tejente.Knowledge.Exports.Domain.{Export, VaultRefs}

  @ref "vault_" <> String.duplicate("a", 64)
  @other "vault_" <> String.duplicate("b", 64)
  @now ~U[2027-01-01 10:00:00Z]

  describe "the contents a line refers to" do
    test "NX6 a vault_ref of a stored object, wherever it is nested" do
      line = %{
        "data" => %{"f" => %{"versions" => [%{"$am" => %{"vault_ref" => @ref}}]}},
        "snapshot" => %{"f" => %{"source" => %{"$am" => %{"vault_ref" => @other}}}}
      }

      assert Enum.sort(VaultRefs.of("knowledge.claims", line)) == [@ref, @other]
    end

    test "NX6 the vault field of an event and the stream of a file kept with no document" do
      event = %{"stream" => "vault:" <> @ref, "data" => %{"f" => %{"vault" => @other}}}
      assert Enum.sort(VaultRefs.of("knowledge.events", event)) == [@ref, @other]
    end

    test "NX6 what somebody wrote names no content" do
      line = %{
        "data" => %{
          "$m" => [["vault_ref", @ref]],
          "f" => %{"text" => @ref, "fields" => %{"$m" => [["vault", @ref]]}}
        },
        "title" => @ref
      }

      assert VaultRefs.of("knowledge.claims", line) == []
    end
  end

  test "NX9 a ready export lasts seven days and is expired after them" do
    export = %{
      Export.new("export_1", "boss", @now)
      | state: :ready,
        expires_at: DateTime.add(@now, Export.retention_seconds())
    }

    assert Export.retention_seconds() == 7 * 86_400
    assert Export.downloadable?(export, DateTime.add(@now, 7 * 86_400 - 1))
    refute Export.downloadable?(export, DateTime.add(@now, 7 * 86_400))
    assert Export.view(export, DateTime.add(@now, 7 * 86_400)).state == :expired
    refute Export.downloadable?(Export.new("export_2", "boss", @now), @now)
  end

  test "NX1 what is seen of an export says nothing of where it is kept" do
    export = %{Export.new("export_1", "boss", @now) | holder: "h", ref: @ref, refs: [@ref]}
    view = Export.view(export, @now)
    refute Map.has_key?(view, :ref)
    refute Map.has_key?(view, :refs)
    refute Map.has_key?(view, :holder)
  end

  describe "what the vault keeps" do
    setup do
      path = Path.join(System.tmp_dir!(), "sealed-#{System.unique_integer([:positive])}")
      File.write!(path, "PK the package")
      on_exit(fn -> File.rm(path) end)
      %{path: path}
    end

    test "NX10 is the package behind random bytes, so no document is ever the same object",
         %{path: path} do
      {salt, hex} = Sealed.seal(path)
      kept = salt |> Sealed.content(path) |> Enum.join()

      assert byte_size(kept) == Sealed.salt_bytes() + byte_size("PK the package")
      assert hex == Base.encode16(:crypto.hash(:sha256, kept), case: :lower)
      refute hex == Base.encode16(:crypto.hash(:sha256, "PK the package"), case: :lower)
      refute Sealed.seal(path) == {salt, hex}
    end

    test "NX10 the package comes out whatever the size of the blocks read", %{path: path} do
      {salt, _} = Sealed.seal(path)
      kept = salt |> Sealed.content(path) |> Enum.join()

      for size <- [1, 5, 31, 32, 33, 1000] do
        blocks = for <<block::binary-size(^size) <- kept>>, do: block
        rest = binary_part(kept, length(blocks) * size, rem(byte_size(kept), size))
        assert Enum.join(Sealed.unsalted(blocks ++ [rest])) == "PK the package"
      end
    end
  end

  describe "the folder it is written in" do
    setup do
      base = Path.join(System.tmp_dir!(), "workspace-#{System.unique_integer([:positive])}")
      Application.put_env(:tejente_knowledge, :export_dir, base)

      on_exit(fn ->
        Application.delete_env(:tejente_knowledge, :export_dir)
        File.rm_rf!(base)
      end)

      %{base: base}
    end

    test "NX12 is closed to others and removed when the work ends or fails", %{base: base} do
      Workspace.with_dir(fn dir ->
        assert Bitwise.band(File.stat!(dir).mode, 0o777) == 0o700
        assert Bitwise.band(File.stat!(base).mode, 0o777) == 0o700
        File.write!(Path.join(dir, "package.zip"), "content")
      end)

      assert File.ls!(base) == []

      assert_raise RuntimeError, fn -> Workspace.with_dir(fn _ -> raise "boom" end) end
      assert File.ls!(base) == []
    end

    test "NX12 is removed when the process that works in it is killed", %{base: base} do
      test = self()

      {pid, ref} =
        spawn_monitor(fn ->
          Workspace.with_dir(fn dir ->
            File.write!(Path.join(dir, "package.zip"), "content")
            send(test, :written)
            Process.sleep(:infinity)
          end)
        end)

      assert_receive :written
      Process.exit(pid, :kill)
      assert_receive {:DOWN, ^ref, _, _, :killed}
      assert eventually(fn -> File.ls!(base) == [] end)
    end

    test "NX12 what a dead server left is swept once nothing touches it", %{base: base} do
      left = Path.join(base, "left")
      File.mkdir_p!(left)
      File.write!(Path.join(left, "package.zip"), "content")

      :ok = Workspace.sweep(900)
      assert File.ls!(base) == ["left"]

      for path <- [left, Path.join(left, "package.zip")],
          do: File.touch!(path, System.os_time(:second) - 1000)

      :ok = Workspace.sweep(900)
      assert File.ls!(base) == []
    end

    test "NX12 a folder that is a link is not used", %{base: base} do
      elsewhere = base <> "-elsewhere"
      File.mkdir_p!(elsewhere)
      File.ln_s!(elsewhere, base)
      on_exit(fn -> File.rm_rf!(elsewhere) end)

      assert_raise File.Error, fn -> Workspace.with_dir(fn _ -> :ok end) end
      assert File.ls!(elsewhere) == []
    end
  end

  test "NX8 the lease is renewed while the work goes on and stops with it" do
    test = self()
    dir = System.tmp_dir!()

    lease =
      Lease.start(
        fn progress ->
          send(test, {:renewed, progress})
          true
        end,
        Path.join(dir, "no-such-export-dir-#{System.unique_integer([:positive])}"),
        10
      )

    assert_receive {:renewed, _}
    Lease.progress(lease, "files", 1, 2)
    assert_receive {:renewed, %{"step" => "files", "done" => 1, "total" => 2}}
    assert Lease.stop(lease) == :ok
    refute Process.alive?(lease)
  end

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(20) && eventually(fun, tries - 1)
    end
  end
end
