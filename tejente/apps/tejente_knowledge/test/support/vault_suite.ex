defmodule Tejente.Knowledge.Test.VaultSuite do
  @moduledoc """
  What every vault does (AD1, AD7), written once: `use` it with `vault: Module` and a
  `vault_setup/0` in the module that answers `%{scope:, other:}`, two networks on an empty vault.
  """

  defmacro __using__(opts) do
    vault = Keyword.fetch!(opts, :vault)
    [preamble(vault), file_tests(), stream_tests()]
  end

  defp preamble(vault) do
    quote do
      alias Tejente.Knowledge.Test.VaultSuite

      @vault unquote(vault)
      @block 1_048_576

      setup do: vault_setup()

      defp meta(changes \\ %{}), do: VaultSuite.meta(changes)
      defp source(size, seed \\ 1), do: VaultSuite.source(size, seed)
      defp sha(content), do: VaultSuite.sha(content)
      defp bytes(size, seed \\ 1), do: source(size, seed) |> Enum.join()
    end
  end

  # what a vault does with a whole file
  defp file_tests do
    quote do
      test "AD1 keeps a file and gives it back with its meta, whole or as a stream", %{
        scope: scope
      } do
        assert {:ok, %{ref: "vault_" <> hash = ref, fingerprint: "sha256:" <> hash}} =
                 @vault.put(scope, "secret contract text", meta())

        assert sha("secret contract text") == "sha256:" <> hash
        assert @vault.exists?(scope, ref)

        assert %{content: "secret contract text", meta: kept} = @vault.get(scope, ref)

        assert %{
                 name: "a.txt",
                 media_type: "text/plain",
                 area: "projects",
                 visibility: "area",
                 retain_until: nil,
                 fingerprint: "sha256:" <> ^hash
               } = kept

        assert %{stream: stream, size: 20, meta: ^kept} = @vault.open(scope, ref)
        assert Enum.join(stream) == "secret contract text"
      end

      test "AD1 keeps an empty file", %{scope: scope} do
        {:ok, %{ref: ref}} = @vault.put(scope, "", meta())
        assert %{content: ""} = @vault.get(scope, ref)
        assert %{size: 0, stream: stream} = @vault.open(scope, ref)
        assert Enum.join(stream) == ""
      end

      test "AD1 stores the same content once and never shortens retention", %{scope: scope} do
        later = ~U[2030-01-01 00:00:00Z]
        sooner = ~U[2027-01-01 00:00:00Z]

        {:ok, a} = @vault.put(scope, "x", meta(%{retain_until: later}))
        {:ok, b} = @vault.put(scope, "x", meta(%{retain_until: sooner, name: "b.txt"}))
        {:ok, c} = @vault.put(scope, "x", meta(%{retain_until: nil}))

        assert a == b and b == c
        assert @vault.list_expired(scope, ~U[2028-01-01 00:00:00Z]) == []
        assert @vault.list_expired(scope, ~U[2031-01-01 00:00:00Z]) == [a.ref]
        assert DateTime.compare(@vault.get(scope, a.ref).meta.retain_until, later) == :eq
      end

      test "AD1 a shred makes a file unreadable, and may be repeated", %{scope: scope} do
        {:ok, %{ref: ref}} = @vault.put(scope, "x", meta())
        :ok = @vault.shred(scope, ref)
        :ok = @vault.shred(scope, ref)

        assert @vault.get(scope, ref) == nil
        assert @vault.open(scope, ref) == nil
        refute @vault.exists?(scope, ref)
        assert @vault.get(scope, "vault_../../etc/passwd") == nil
        :ok = @vault.shred(scope, "vault_../../etc/passwd")

        # the same content can be kept again
        {:ok, %{ref: ^ref}} = @vault.put(scope, "x", meta())
        assert %{content: "x"} = @vault.get(scope, ref)
      end

      test "AD1 a network reads only its own files, and purge removes its own", %{
        scope: scope,
        other: other
      } do
        {:ok, %{ref: ref}} = @vault.put(scope, "acme only", meta())
        {:ok, %{ref: kept}} = @vault.put(other, "globex only", meta())

        assert @vault.get(other, ref) == nil
        refute @vault.exists?(other, ref)
        :ok = @vault.purge(scope)
        :ok = @vault.purge(scope)

        assert @vault.get(scope, ref) == nil
        assert %{content: "globex only"} = @vault.get(other, kept)
      end
    end
  end

  # files that arrive as streams, and parts
  defp stream_tests do
    quote do
      test "CU20 keeps a stream larger than several parts, and reads it back byte for byte", %{
        scope: scope
      } do
        size = 12 * @block + 123
        content = bytes(size)
        fingerprint = sha(content)

        assert {:ok, %{ref: ref, fingerprint: ^fingerprint}} =
                 @vault.put_stream(scope, source(size), meta(), fingerprint)

        assert %{size: ^size, stream: stream} = @vault.open(scope, ref)
        assert stream |> Enum.join() |> sha() == fingerprint
        assert %{content: whole} = @vault.get(scope, ref)
        assert sha(whole) == fingerprint
      end

      test "CU20 keeps streams that end exactly on a block, one byte past it, and empty", %{
        scope: scope
      } do
        for size <- [0, @block, @block + 1, 2 * @block] do
          content = bytes(size, 3)
          {:ok, %{ref: ref}} = @vault.put_stream(scope, source(size, 3), meta(), sha(content))
          assert %{size: ^size, stream: stream} = @vault.open(scope, ref)
          assert Enum.join(stream) == content
        end
      end

      test "CU20 stores nothing of a stream that is not what was announced", %{scope: scope} do
        announced = sha("something else")

        for size <- [10, 12 * @block] do
          assert @vault.put_stream(scope, source(size), meta(), announced) ==
                   {:error, :hash_mismatch}
        end

        assert @vault.put_stream(scope, source(10), meta(), "md5:abc") ==
                 {:error, :invalid_fingerprint}

        refute @vault.exists?(scope, "vault_" <> String.slice(announced, 7..-1//1))
      end

      test "CU20 a source that fails leaves nothing and its error comes out", %{scope: scope} do
        content = bytes(12 * @block)

        failing =
          Stream.concat(
            source(12 * @block),
            Stream.map([1], fn _ -> raise "part 2 cannot be opened" end)
          )

        assert_raise RuntimeError, "part 2 cannot be opened", fn ->
          @vault.put_stream(scope, failing, meta(), sha(content))
        end

        refute @vault.exists?(scope, "vault_" <> String.slice(sha(content), 7..-1//1))
      end

      test "CU20 content put whole and then as a stream is one file", %{scope: scope} do
        content = bytes(@block + 10)
        {:ok, stored} = @vault.put(scope, content, meta())

        assert {:ok, ^stored} =
                 @vault.put_stream(scope, source(@block + 10), meta(), sha(content))

        assert %{content: ^content} = @vault.get(scope, stored.ref)
      end

      test "CU19 parts are kept, listed, read and dropped", %{scope: scope} do
        upload = "upload-" <> Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)
        {:ok, handle} = @vault.stage_open(scope, upload, 1)
        {:ok, handle} = @vault.stage_write(handle, "part one")
        {:ok, %{size: 8}} = @vault.stage_close(handle)

        assert @vault.stage_parts(scope, upload) == %{1 => 8}
        assert @vault.stage_stream(scope, upload, 1) |> Enum.join() == "part one"
        :ok = @vault.stage_drop(scope, upload)
        assert @vault.stage_parts(scope, upload) == %{}
      end

      test "CU19 a part sent again replaces the first, a long one is read back and an aborted one is not kept",
           %{scope: scope, other: other} do
        upload = VaultSuite.upload()
        :ok = VaultSuite.stage(@vault, scope, upload, 1, ["first version"])
        content = bytes(3 * @block + 5)
        :ok = VaultSuite.stage(@vault, scope, upload, 1, [content])
        :ok = VaultSuite.stage(@vault, scope, upload, 2, ["two"])

        {:ok, handle} = @vault.stage_open(scope, upload, 3)
        {:ok, handle} = @vault.stage_write(handle, "given up")
        :ok = @vault.stage_abort(handle)

        assert @vault.stage_parts(scope, upload) == %{1 => byte_size(content), 2 => 3}
        assert @vault.stage_stream(scope, upload, 1) |> Enum.join() == content
        assert @vault.stage_parts(other, upload) == %{}
        assert @vault.stage_open(scope, "../x", 1) == {:error, :invalid_upload}
      end

      test "CU23 the sweep removes the uploads written before the time given, and only those", %{
        scope: scope
      } do
        upload = VaultSuite.upload()
        :ok = VaultSuite.stage(@vault, scope, upload, 1, ["part"])

        assert @vault.stage_sweep(scope, DateTime.add(DateTime.utc_now(), -3600)) == []
        assert @vault.stage_parts(scope, upload) == %{1 => 4}
        assert @vault.stage_sweep(scope, DateTime.add(DateTime.utc_now(), 3600)) == [upload]
        assert @vault.stage_parts(scope, upload) == %{}
      end

      test "CU23 binding an upload to a document and purging leave no part", %{scope: scope} do
        upload = VaultSuite.upload()
        :ok = VaultSuite.stage(@vault, scope, upload, 1, ["part"])
        :ok = @vault.stage_bind(scope, upload, "document_1")
        :ok = @vault.stage_drop_document(scope, "document_other")
        assert @vault.stage_parts(scope, upload) == %{1 => 4}
        :ok = @vault.purge(scope)
        assert @vault.stage_parts(scope, upload) == %{}
      end
    end
  end

  @doc "An upload id as the links make them."
  def upload, do: "upload-" <> Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)

  @doc "Keeps `pieces` as part `number` of `upload`."
  def stage(vault, scope, upload, number, pieces) do
    {:ok, handle} = vault.stage_open(scope, upload, number)

    handle =
      Enum.reduce(pieces, handle, fn data, handle ->
        {:ok, handle} = vault.stage_write(handle, data)
        handle
      end)

    {:ok, _} = vault.stage_close(handle)
    :ok
  end

  @doc false
  def meta(changes) do
    Map.merge(
      %{
        name: "a.txt",
        media_type: "text/plain",
        area: "projects",
        visibility: "area",
        retain_until: nil
      },
      changes
    )
  end

  @doc "`size` bytes in pieces of at most 700,000, the same for the same `seed`, never all in memory."
  def source(size, seed) do
    base = :sha512 |> :crypto.hash(<<seed::64>>) |> :binary.copy(20_000)

    Stream.unfold(0, fn
      offset when offset >= size ->
        nil

      offset ->
        n = min(700_000, size - offset)
        {binary_part(base, rem(offset, 500_000), n), offset + n}
    end)
  end

  @doc false
  def sha(content),
    do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, content), case: :lower)
end
