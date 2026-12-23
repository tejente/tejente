defmodule Tejente.Knowledge.VaultBlocksTest do
  # CU20: the disk vault seals in blocks and still opens what the single-block format stored.
  # Like AdaptersTest it owns the DiskVault configuration of the node while it runs.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault

  @legacy_dir Path.expand("../../fixtures/vault_v1", __DIR__)
  @legacy_key "tejente-vault-fixture-key-32by!!"
  @legacy_ref "vault_fb5de2e924c9bd38e6cca2cdf6e22476cbc6a85ea44b414296b0ce39d1003f93"

  # What the fixture holds: written by the single-block code (SPRINT-073), before blocks existed.
  defp legacy_content,
    do: for(i <- 0..2999, into: <<>>, do: <<rem(i * 7 + div(i, 256), 256)>>) <> "end of fixture"

  defp configure(dir, key) do
    previous = Application.get_env(:tejente_knowledge, DiskVault)
    Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: key)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, DiskVault, previous),
        else: Application.delete_env(:tejente_knowledge, DiskVault)
    end)
  end

  test "CU20 a file written by the single-block format opens byte for byte" do
    # a copy: opening must never write into the committed fixture
    dir = Path.join(System.tmp_dir!(), "vault-legacy-#{System.unique_integer([:positive])}")
    File.cp_r!(@legacy_dir, dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    configure(dir, @legacy_key)

    scope = Scope.new("fixture-net")
    assert %{content: content, meta: meta} = DiskVault.get(scope, @legacy_ref)
    assert content == legacy_content()
    assert meta.name == "fixture.bin"
    assert meta.fingerprint == "sha256:" <> String.replace_prefix(@legacy_ref, "vault_", "")
    assert byte_size(content) == 3014
  end

  # -- blocks ----------------------------------------------------------------------------

  @block 1_048_576
  @key :binary.copy(<<7>>, 32)

  defp meta,
    do: %{
      name: "big.bin",
      media_type: "application/octet-stream",
      area: "projects",
      visibility: "area",
      retain_until: nil
    }

  # `size` bytes in pieces of at most 700,000, the same for the same `seed`, never all in memory
  defp source(size, seed) do
    base = :crypto.hash(:sha512, <<seed::64>>) |> :binary.copy(20_000)

    Stream.unfold(0, fn
      offset when offset >= size ->
        nil

      offset ->
        n = min(700_000, size - offset)
        {binary_part(base, rem(offset, 500_000), n), offset + n}
    end)
  end

  defp fingerprint(stream) do
    hash =
      stream
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    "sha256:" <> Base.encode16(hash, case: :lower)
  end

  defp vault do
    dir = Path.join(System.tmp_dir!(), "vault-blocks-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)
    configure(dir, @key)
    %{dir: dir, scope: Scope.new("acme")}
  end

  defp put!(scope, size, seed \\ 1) do
    fp = fingerprint(source(size, seed))

    assert {:ok, %{ref: ref, fingerprint: ^fp}} =
             DiskVault.put_stream(scope, source(size, seed), meta(), fp)

    {ref, fp}
  end

  defp bin(dir, scope, ref), do: Path.join([dir, scope.network_id, ref <> ".bin"])

  defp read_all(scope, ref) do
    %{stream: stream} = DiskVault.open(scope, ref)
    Enum.join(stream)
  end

  describe "blocks" do
    setup do: vault()

    test "CU20 a file of any length is sealed in blocks and opens the same", %{scope: scope} do
      for size <- [0, 1, @block - 1, @block, @block + 1, 3 * @block + 17] do
        {ref, fp} = put!(scope, size)

        assert %{size: ^size, meta: %{fingerprint: ^fp, name: "big.bin"}} =
                 DiskVault.open(scope, ref)

        assert fingerprint(read_all(scope, ref) |> List.wrap()) == fp
        assert byte_size(read_all(scope, ref)) == size
        assert DiskVault.exists?(scope, ref)
      end
    end

    test "CU20 a file of blocks is not readable on disk and the blocks of a put cannot be told",
         %{
           dir: dir,
           scope: scope
         } do
      {ref, _} = put!(scope, 2 * @block)
      plain = source(2 * @block, 1) |> Enum.at(0) |> binary_part(0, 4_000)
      refute File.read!(bin(dir, scope, ref)) =~ plain
      assert File.read!(bin(dir, scope, ref)) |> binary_part(0, 4) == "TJVB"
      assert File.stat!(bin(dir, scope, ref)).size == 9 + 2 * (@block + 16)
    end

    test "CU20 the same content is stored once, whichever way it arrives", %{scope: scope} do
      content = Enum.join(source(5_000, 3))
      {:ok, %{ref: ref}} = DiskVault.put(scope, content, meta())

      assert {:ok, %{ref: ^ref}} =
               DiskVault.put_stream(scope, source(5_000, 3), meta(), fingerprint([content]))

      assert %{content: ^content} = DiskVault.get(scope, ref)
    end

    test "CU20 a file that is not the announced hash stores nothing", %{dir: dir, scope: scope} do
      wrong = "sha256:" <> String.duplicate("a", 64)

      assert {:error, :hash_mismatch} =
               DiskVault.put_stream(scope, source(3 * @block, 1), meta(), wrong)

      assert File.ls!(Path.join(dir, scope.network_id)) == []

      # also over a file that exists: the check is on what arrived
      {ref, fp} = put!(scope, 2 * @block)
      assert {:error, :hash_mismatch} = DiskVault.put_stream(scope, source(10, 9), meta(), fp)
      assert DiskVault.exists?(scope, ref)
    end

    test "CU20 a block taken out, repeated, reordered, altered or added after the end refuses the file",
         %{dir: dir, scope: scope} do
      {ref, _} = put!(scope, 4 * @block + 5)
      path = bin(dir, scope, ref)
      original = File.read!(path)
      stride = @block + 16
      block = fn i -> binary_part(original, 9 + i * stride, stride) end
      last = binary_part(original, 9 + 4 * stride, byte_size(original) - 9 - 4 * stride)
      head = binary_part(original, 0, 9)

      refuse = fn name, data ->
        File.write!(path, data)

        assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
          read_all(scope, ref)
        end

        assert name
      end

      refuse.(
        "last block removed",
        binary_part(original, 0, byte_size(original) - byte_size(last))
      )

      refuse.("cut in the middle of a block", binary_part(original, 0, byte_size(original) - 100))
      refuse.("first block removed", head <> block.(1) <> block.(2) <> block.(3) <> last)

      refuse.(
        "a block in the middle removed",
        head <> block.(0) <> block.(1) <> block.(3) <> last
      )

      refuse.(
        "a block repeated",
        head <> block.(0) <> block.(1) <> block.(1) <> block.(2) <> block.(3) <> last
      )

      refuse.(
        "two blocks swapped",
        head <> block.(0) <> block.(2) <> block.(1) <> block.(3) <> last
      )

      refuse.("bytes added", original <> "x")
      refuse.("a whole block added", original <> block.(0))
      refuse.("one bit changed", flip(original, 9 + 2 * stride + 100))
      refuse.("tag changed", flip(original, byte_size(original) - 1))

      File.write!(path, original)
      assert byte_size(read_all(scope, ref)) == 4 * @block + 5
    end

    test "CU20 a file of blocks does not open as another file, or with another key", %{
      dir: dir,
      scope: scope
    } do
      {a, _} = put!(scope, 2 * @block, 1)
      {b, _} = put!(scope, 2 * @block, 2)
      File.cp!(bin(dir, scope, b), bin(dir, scope, a))

      assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
        read_all(scope, a)
      end

      configure(dir, :binary.copy(<<8>>, 32))

      assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
        read_all(scope, b)
      end
    end

    test "CU20 a file above what get holds in memory is not given whole, and open still streams it",
         %{scope: scope} do
      previous = Application.get_env(:tejente_knowledge, DiskVault)

      Application.put_env(
        :tejente_knowledge,
        DiskVault,
        Keyword.put(previous, :max_whole_bytes, 1_000)
      )

      {ref, _} = put!(scope, 5_000)
      assert DiskVault.get(scope, ref) == nil
      assert byte_size(read_all(scope, ref)) == 5_000

      {:ok, %{ref: small}} = DiskVault.put(scope, "small", meta())
      assert %{content: "small"} = DiskVault.get(scope, small)
    end

    test "CU20 shred and purge remove a file of blocks", %{dir: dir, scope: scope} do
      {ref, _} = put!(scope, 2 * @block)
      :ok = DiskVault.shred(scope, ref)
      assert DiskVault.open(scope, ref) == nil
      refute DiskVault.exists?(scope, ref)
      assert File.ls!(Path.join(dir, scope.network_id)) == []
    end

    test "CU23 a record that fails after the content took its name takes the content with it", %{
      dir: dir,
      scope: scope
    } do
      config = Application.get_env(:tejente_knowledge, DiskVault)
      fp = fingerprint(source(3_000, 5))
      ref = "vault_" <> String.replace_prefix(fp, "sha256:", "")
      bin = Path.join([dir, scope.network_id, ref <> ".bin"])
      me = self()

      write = fn io, data ->
        if IO.iodata_to_binary(data) =~ ~s("fingerprint") do
          send(me, {:content_in_place, File.regular?(bin)})
          {:error, :enospc}
        else
          :file.write(io, data)
        end
      end

      Application.put_env(:tejente_knowledge, DiskVault, config ++ [write: write])
      on_exit(fn -> Application.put_env(:tejente_knowledge, DiskVault, config) end)

      assert {:error, :no_space} = DiskVault.put_stream(scope, source(3_000, 5), meta(), fp)
      assert_received {:content_in_place, true}
      assert File.ls!(Path.join(dir, scope.network_id)) == []
    end

    test "CU23 a record that cannot be written leaves no file of the content behind", %{
      dir: dir,
      scope: scope
    } do
      fp = fingerprint(source(3_000, 5))
      ref = "vault_" <> String.replace_prefix(fp, "sha256:", "")
      # a folder where the record goes: the write fails after the content was sealed
      File.mkdir_p!(Path.join([dir, scope.network_id, ref <> ".json"]))

      assert {:error, :unavailable} = DiskVault.put_stream(scope, source(3_000, 5), meta(), fp)
      left = File.ls!(Path.join(dir, scope.network_id))
      assert left == [ref <> ".json"]
    end

    test "CU20 an old file opens through open as well, whole", %{} do
      dir = Path.join(System.tmp_dir!(), "vault-legacy-#{System.unique_integer([:positive])}")
      File.cp_r!(@legacy_dir, dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      configure(dir, @legacy_key)
      scope = Scope.new("fixture-net")

      assert %{stream: stream, size: 3014} = DiskVault.open(scope, @legacy_ref)
      assert Enum.join(stream) == legacy_content()
      assert DiskVault.exists?(scope, @legacy_ref)
    end

    defp flip(data, at) do
      <<byte>> = binary_part(data, at, 1)

      binary_part(data, 0, at) <>
        <<Bitwise.bxor(byte, 1)>> <> binary_part(data, at + 1, byte_size(data) - at - 1)
    end
  end

  describe "staged parts" do
    setup do: vault()

    defp stage!(scope, id, n, content) do
      assert {:ok, handle} = DiskVault.stage_open(scope, id, n)

      handle =
        content
        |> Enum.reduce(handle, fn piece, handle ->
          assert {:ok, handle} = DiskVault.stage_write(handle, piece)
          handle
        end)

      assert {:ok, info} = DiskVault.stage_close(handle)
      info
    end

    @upload "u" <> String.duplicate("a", 42)

    test "CU23 a part is kept encrypted, with its size and hash, and read back in order", %{
      dir: dir,
      scope: scope
    } do
      size = 2 * @block + 99
      content = source(size, 4)
      info = stage!(scope, @upload, 2, content)
      assert info.size == size
      assert info.sha256 == fingerprint(source(size, 4)) |> String.replace_prefix("sha256:", "")
      stage!(scope, @upload, 1, source(10, 5))

      assert DiskVault.stage_parts(scope, @upload) == %{1 => 10, 2 => size}
      assert Enum.join(DiskVault.stage_stream(scope, @upload, 2)) == Enum.join(source(size, 4))

      for file <- Path.wildcard(Path.join([dir, scope.network_id, ".stage", "**", "*"])),
          File.regular?(file),
          do: refute(File.read!(file) =~ binary_part(Enum.join(source(size, 4)), 0, 2_000))

      assert DiskVault.stage_parts(scope, "u" <> String.duplicate("b", 42)) == %{}
    end

    test "CU23 a part sent again replaces the first, under another key", %{dir: dir, scope: scope} do
      stage!(scope, @upload, 1, source(@block + 3, 6))
      path = Path.join([dir, scope.network_id, ".stage", @upload, "1.part"])
      first = File.read!(path)

      stage!(scope, @upload, 1, source(@block + 3, 6))
      second = File.read!(path)

      # the same bytes, a new salt and key: no block is sealed twice under the same key
      assert binary_part(first, 0, 9) == binary_part(second, 0, 9)
      refute binary_part(first, 9, 16) == binary_part(second, 9, 16)
      refute binary_part(first, 25, 1_000) == binary_part(second, 25, 1_000)

      assert Enum.join(DiskVault.stage_stream(scope, @upload, 1)) ==
               Enum.join(source(@block + 3, 6))

      stage!(scope, @upload, 1, source(7, 8))
      assert DiskVault.stage_parts(scope, @upload) == %{1 => 7}
    end

    test "CU19 CU23 a part altered or moved to another part or upload does not open", %{
      dir: dir,
      scope: scope
    } do
      stage!(scope, @upload, 1, source(@block + 3, 6))
      stage!(scope, @upload, 2, source(@block + 3, 7))
      stage = Path.join([dir, scope.network_id, ".stage", @upload])

      File.cp!(Path.join(stage, "2.part"), Path.join(stage, "1.part"))

      assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
        Enum.join(DiskVault.stage_stream(scope, @upload, 1))
      end

      stage!(scope, @upload, 1, source(@block + 3, 6))
      data = File.read!(Path.join(stage, "1.part"))
      File.write!(Path.join(stage, "1.part"), flip(data, byte_size(data) - 3))

      assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
        Enum.join(DiskVault.stage_stream(scope, @upload, 1))
      end
    end

    test "CU23 dropping an upload and sweeping the old ones removes the parts", %{
      dir: dir,
      scope: scope
    } do
      old = "o" <> String.duplicate("a", 42)
      stage!(scope, old, 1, source(100, 1))
      stage!(scope, @upload, 1, source(100, 1))
      stage_dir = fn id -> Path.join([dir, scope.network_id, ".stage", id]) end

      long_ago = System.os_time(:second) - 100_000

      for path <- [stage_dir.(old), Path.join(stage_dir.(old), "1.part")],
          do: File.touch!(path, long_ago)

      assert DiskVault.stage_sweep(scope, DateTime.add(DateTime.utc_now(), -3_600)) == [old]
      refute File.exists?(stage_dir.(old))
      assert File.exists?(stage_dir.(@upload))

      :ok = DiskVault.stage_drop(scope, @upload)
      refute File.exists?(stage_dir.(@upload))
      assert DiskVault.stage_drop(scope, @upload) == :ok
      assert DiskVault.stage_sweep(Scope.new("nobody"), DateTime.utc_now()) == []
    end

    test "CU23 the sweep goes on when something in the stage folder is not what it expects", %{
      dir: dir,
      scope: scope
    } do
      old = "o" <> String.duplicate("a", 42)
      stage!(scope, old, 1, source(100, 1))
      root = Path.join([dir, scope.network_id, ".stage"])
      # a file where a folder is expected, and a dangling link
      File.write!(Path.join(root, "stray"), "x")
      File.ln_s!(Path.join(root, "nowhere"), Path.join(root, "dangling"))
      long_ago = System.os_time(:second) - 100_000
      File.touch!(Path.join(root, old), long_ago)
      File.touch!(Path.join([root, old, "1.part"]), long_ago)

      assert old in DiskVault.stage_sweep(scope, DateTime.add(DateTime.utc_now(), -3_600))
      refute File.exists?(Path.join(root, old))
    end

    test "CU23 a part that cannot be written for lack of room says so and leaves nothing", %{
      dir: dir,
      scope: scope
    } do
      previous = Application.get_env(:tejente_knowledge, DiskVault)
      {:ok, written} = Agent.start_link(fn -> 0 end)

      # room for 2 MB, as a disk that fills up
      write = fn io, data ->
        used =
          Agent.get_and_update(
            written,
            &{&1 + IO.iodata_length(data), &1 + IO.iodata_length(data)}
          )

        if used > 2_000_000, do: {:error, :enospc}, else: :file.write(io, data)
      end

      Application.put_env(:tejente_knowledge, DiskVault, Keyword.put(previous, :write, write))
      {:ok, handle} = DiskVault.stage_open(scope, @upload, 1)

      result =
        Enum.reduce_while(source(5 * @block, 1), handle, fn piece, handle ->
          case DiskVault.stage_write(handle, piece) do
            {:ok, handle} -> {:cont, handle}
            {:error, reason} -> {:halt, reason}
          end
        end)

      assert result == :no_space
      :ok = DiskVault.stage_abort(handle)
      stage = Path.join([dir, scope.network_id, ".stage", @upload])
      assert not File.exists?(stage) or File.ls!(stage) == []
      assert DiskVault.stage_parts(scope, @upload) == %{}

      # and a file sealed into the vault, too
      Agent.update(written, fn _ -> 0 end)
      fp = fingerprint(source(5 * @block, 1))
      assert {:error, :no_space} = DiskVault.put_stream(scope, source(5 * @block, 1), meta(), fp)
      assert File.ls!(Path.join(dir, scope.network_id)) |> Enum.reject(&(&1 == ".stage")) == []
    end
  end
end
