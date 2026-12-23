defmodule Tejente.Knowledge.ProbeVaultTest do
  # ON5, ON7: the probe of the vault writes, reads back and removes, and leaves nothing behind.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Application.ProbeVault
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault

  # A vault that fails the way the test asks and tells the test what was purged.
  defmodule Faulty do
    def put(_scope, content, _meta) do
      case mode() do
        :cannot_write -> {:error, :no_space}
        :raises_on_write -> raise File.Error, reason: :erofs, action: "write file", path: "/x"
        _ -> stored(content)
      end
    end

    defp stored(content) do
      Process.put(:stored, content)
      {:ok, %{ref: "vault_x", fingerprint: "sha256:x"}}
    end

    def get(_scope, _ref) do
      case mode() do
        :other_content -> %{content: "something else", meta: %{}}
        :not_there -> nil
        :raises_on_read -> raise "vault file cannot be opened"
        _ -> %{content: Process.get(:stored), meta: %{}}
      end
    end

    def purge(scope) do
      send(self(), {:purged, scope.network_id})
      if mode() == :cannot_remove, do: raise("cannot remove"), else: :ok
    end

    defp mode, do: Process.get(:mode)
  end

  defp probe(mode) do
    Process.put(:mode, mode)
    ProbeVault.run(%{vault: Faulty})
  end

  test "ON5 a vault that writes, reads back and removes is correct" do
    assert probe(:ok) == :ok
  end

  test "ON5 a vault that cannot write is refused" do
    assert probe(:cannot_write) == {:error, :write_failed}
    assert probe(:raises_on_write) == {:error, :write_failed}
  end

  test "ON5 a vault that reads back something else, or nothing, is refused" do
    assert probe(:other_content) == {:error, :mismatch}
    assert probe(:not_there) == {:error, :read_failed}
    assert probe(:raises_on_read) == {:error, :read_failed}
  end

  test "ON5 a vault that cannot remove is refused" do
    assert probe(:cannot_remove) == {:error, :remove_failed}
  end

  test "ON6 it reports what failed: the path and the reason of a file error, the kind of any other" do
    assert reported(:raises_on_write) ==
             [{:write_failed, "could not write file \"/x\": read-only file system"}]

    assert reported(:cannot_write) == [{:write_failed, ":no_space"}]
    assert reported(:other_content) == [{:mismatch, ":other_content"}]
    assert reported(:not_there) == [{:read_failed, ":not_found"}]
    assert reported(:raises_on_read) == [{:read_failed, "RuntimeError"}]
    assert reported(:cannot_remove) == [{:remove_failed, "RuntimeError"}]
    assert reported(:ok) == []
  end

  defp reported(mode) do
    Process.put(:mode, mode)
    me = self()
    ProbeVault.run(%{vault: Faulty, report: &send(me, {:reported, {&1, &2}})})

    receive do
      {:reported, what} -> [what]
    after
      0 -> []
    end
  end

  test "ON7 the reserved scope cannot be a network id, and is purged also when the probe fails" do
    assert probe(:other_content) == {:error, :mismatch}
    assert_received {:purged, scope}
    refute scope =~ ~r/^[a-z0-9][a-z0-9-]{0,62}$/
  end

  describe "on disk" do
    setup do
      dir = Path.join(System.tmp_dir!(), "probe-vault-#{System.unique_integer([:positive])}")
      previous = Application.get_env(:tejente_knowledge, DiskVault)

      Application.put_env(:tejente_knowledge, DiskVault,
        dir: dir,
        key: :crypto.strong_rand_bytes(32)
      )

      on_exit(fn ->
        File.rm_rf!(dir)

        if previous,
          do: Application.put_env(:tejente_knowledge, DiskVault, previous),
          else: Application.delete_env(:tejente_knowledge, DiskVault)
      end)

      %{dir: dir}
    end

    defp files(dir), do: dir |> Path.join("**") |> Path.wildcard(match_dot: true) |> Enum.sort()

    test "ON7 the vault holds the same files before and after the probe", %{dir: dir} do
      meta = %{
        name: "a.txt",
        media_type: "text/plain",
        area: "a",
        visibility: "private",
        retain_until: nil
      }

      {:ok, %{ref: ref}} = DiskVault.put(Scope.new("acme"), "kept", meta)
      before = files(dir)

      assert ProbeVault.run(%{vault: DiskVault}) == :ok
      assert files(dir) == before
      assert %{content: "kept"} = DiskVault.get(Scope.new("acme"), ref)
    end

    test "ON5 a folder that cannot be written is refused", %{dir: dir} do
      File.mkdir_p!(Path.dirname(dir))
      File.write!(dir, "a file where the folder should be")

      assert ProbeVault.run(%{vault: DiskVault}) == {:error, :write_failed}
    end
  end
end
