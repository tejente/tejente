defmodule Tejente.Knowledge.ProtectedPackageTest do
  # SPRINT-183, ADR-160: the file of an export protected with a password. A low cost of the derivation in tests,
  # but for the one that measures the real one.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.PackagePassword
  alias Tejente.Knowledge.Shared.Infrastructure.ProtectedPackage

  @password "una contraseña de prueba"
  @context "export:net:export_1"
  @header 78
  @block 1_048_576

  setup do
    dir = Path.join(System.tmp_dir!(), "protected-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  defp plain(dir, bytes) do
    path = Path.join(dir, "plain.zip")
    File.write!(path, bytes)
    path
  end

  defp protected!(dir, bytes, password \\ @password) do
    {:ok, lock} = ProtectedPackage.lock(password, @context)
    target = Path.join(dir, "out.tejente")
    :ok = ProtectedPackage.protect(lock, @context, plain(dir, bytes), target)
    File.read!(target)
  end

  # as an import opens it: the key from the first bytes, then the whole file a piece at a time
  defp open(dir, bytes, password \\ @password, piece \\ 300_000) do
    with {:ok, lock} <- ProtectedPackage.unlock(binary_part(bytes, 0, @header), password, "i:1") do
      target = Path.join(dir, "opened.zip")

      with :ok <- ProtectedPackage.unprotect(lock, "i:1", pieces(bytes, piece), target),
           do: {:ok, File.read!(target)}
    end
  end

  defp pieces(bytes, size) do
    Stream.unfold(bytes, fn
      "" -> nil
      <<piece::binary-size(^size), rest::binary>> -> {piece, rest}
      rest -> {rest, ""}
    end)
  end

  defp flip(bytes, at) do
    <<a::binary-size(^at), byte, rest::binary>> = bytes
    a <> <<Bitwise.bxor(byte, 1)>> <> rest
  end

  test "NX20 a file of several blocks opens with its password and holds nothing readable", %{
    dir: dir
  } do
    content = "PK\x03\x04" <> :crypto.strong_rand_bytes(2 * @block + 100)
    sealed = protected!(dir, content)

    assert <<"TJNP", 1, 1, 1_000::32, _::binary>> = sealed
    assert byte_size(sealed) == @header + byte_size(content) + 3 * 16
    assert :binary.match(sealed, binary_part(content, 0, 64)) == :nomatch
    assert ProtectedPackage.protected?(sealed)
    refute ProtectedPackage.protected?(content)
    assert {:ok, ^content} = open(dir, sealed)
    assert {:ok, ^content} = open(dir, sealed, @password, 7_919)
  end

  test "NX20 every writing has its own key, also of the same lock", %{dir: dir} do
    {:ok, lock} = ProtectedPackage.lock(@password, @context)
    source = plain(dir, "the same content")

    [one, two] =
      for name <- ~w(one two) do
        target = Path.join(dir, name)
        :ok = ProtectedPackage.protect(lock, @context, source, target)
        File.read!(target)
      end

    # the salt of the password is the same, that of the file is not, and neither is what is sealed
    assert binary_part(one, 10, 16) == binary_part(two, 10, 16)
    refute binary_part(one, 26, 16) == binary_part(two, 26, 16)
    refute binary_part(one, @header, 16) == binary_part(two, @header, 16)
  end

  test "NI26 a wrong password is told from the first bytes alone", %{dir: dir} do
    sealed = protected!(dir, "content")

    assert ProtectedPackage.unlock(binary_part(sealed, 0, @header), "another password", "i:1") ==
             {:error, :wrong_password}

    assert open(dir, sealed, "") == {:error, :wrong_password}
  end

  test "NI26 a cut, changed, longer or reordered file does not open and leaves nothing", %{
    dir: dir
  } do
    content = :crypto.strong_rand_bytes(2 * @block + 100)
    sealed = protected!(dir, content)

    <<head::binary-size(@header), a::binary-size(@block + 16), b::binary-size(@block + 16),
      last::binary>> = sealed

    damaged = [
      # cut inside a block, and at the end of one
      binary_part(sealed, 0, byte_size(sealed) - 1),
      head <> a <> b,
      head <> a,
      head,
      # a byte changed in the salt of the file, in a block and in the last tag
      flip(sealed, 30),
      flip(sealed, @header + 10),
      flip(sealed, byte_size(sealed) - 1),
      # added, moved, repeated
      sealed <> "x",
      head <> b <> a <> last,
      head <> a <> a <> b <> last
    ]

    for bytes <- damaged do
      assert open(dir, bytes) == {:error, :damaged}
      refute File.exists?(Path.join(dir, "opened.zip"))
    end
  end

  test "NI26 a header of another version or with a cost out of bounds is refused before deriving",
       %{
         dir: dir
       } do
    <<magic::binary-4, version, kdf, _cost::32, rest::binary>> = protected!(dir, "content")

    head = fn version, kdf, cost ->
      binary_part(magic <> <<version, kdf, cost::32>> <> rest, 0, @header)
    end

    assert ProtectedPackage.header(head.(version, kdf, 999)) == {:error, :cost}
    assert ProtectedPackage.header(head.(version, kdf, 4_000_000_000)) == {:error, :cost}
    assert ProtectedPackage.header(head.(2, kdf, 1_000)) == {:error, :unsupported}
    assert ProtectedPackage.header(head.(version, 2, 1_000)) == {:error, :unsupported}
    assert ProtectedPackage.header("TJNP") == {:error, :damaged}
    assert ProtectedPackage.header("PK\x03\x04") == :plain

    assert ProtectedPackage.unlock(head.(version, kdf, 4_000_000_000), @password, "i:1") ==
             {:error, :cost}
  end

  test "NI26 the real cost is 600000, and nothing below it nor far above is taken", %{dir: dir} do
    previous = Application.get_env(:tejente_knowledge, ProtectedPackage, [])
    Application.delete_env(:tejente_knowledge, ProtectedPackage)
    on_exit(fn -> Application.put_env(:tejente_knowledge, ProtectedPackage, previous) end)

    sealed = protected!(dir, "content")
    assert <<_::binary-6, 600_000::32, _::binary>> = sealed
    assert {:ok, "content"} = open(dir, sealed)

    <<start::binary-6, _::32, rest::binary>> = sealed
    head = &binary_part(start <> <<&1::32>> <> rest, 0, @header)
    assert ProtectedPackage.header(head.(599_999)) == {:error, :cost}
    assert ProtectedPackage.header(head.(5_000_001)) == {:error, :cost}
    assert {:ok, _} = ProtectedPackage.header(head.(5_000_000))
  end

  test "NX21 the key of a lock is sealed for one use and never in the clear" do
    {:ok, lock} = ProtectedPackage.lock(@password, @context)
    salt = Base.decode64!(lock["salt"])
    master = :crypto.pbkdf2_hmac(:sha256, @password, salt, lock["iterations"], 32)

    assert :binary.match(Base.decode64!(lock["key"]), master) == :nomatch
    refute inspect(lock) =~ @password

    assert ProtectedPackage.protect(lock, "export:other:export_1", "nowhere", "nowhere") ==
             {:error, :no_key}

    assert ProtectedPackage.unprotect(Map.delete(lock, "key"), @context, [], "nowhere") ==
             {:error, :no_key}
  end

  test "NX19 the password is normalised, has a minimum and a maximum", %{dir: dir} do
    # the same word typed composed and decomposed
    composed = "contraseña larga de prueba"
    decomposed = String.normalize(composed, :nfd)
    refute composed == decomposed
    sealed = protected!(dir, "content", decomposed)
    assert {:ok, "content"} = open(dir, sealed, composed)

    assert PackagePassword.new(String.duplicate("a", 11)) == {:error, :too_short}
    assert PackagePassword.new(String.duplicate("ñ", 12)) == {:ok, String.duplicate("ñ", 12)}
    assert PackagePassword.new(String.duplicate("a", 256)) == {:ok, String.duplicate("a", 256)}
    assert PackagePassword.new(String.duplicate("a", 257)) == {:error, :too_long}
    assert PackagePassword.new(<<255, 254>> <> "aaaaaaaaaaaa") == {:error, :invalid}
    assert PackagePassword.new(nil) == {:error, :invalid}
    assert ProtectedPackage.lock("short", @context) == {:error, {:password, :too_short}}
  end
end
