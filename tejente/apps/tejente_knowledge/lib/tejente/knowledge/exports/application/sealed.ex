defmodule Tejente.Knowledge.Exports.Application.Sealed do
  @moduledoc false
  # What the vault keeps of an export (EX10): random bytes and then the package. The vault keeps one object per
  # content, so without them the same zip deposited by whoever downloaded it would be the same object, and
  # removing the export would destroy their document.
  @salt 32

  def salt_bytes, do: @salt

  @doc "The random bytes and the fingerprint of what will be kept."
  @spec seal(Path.t()) :: {binary(), String.t()}
  def seal(path) do
    salt = :crypto.strong_rand_bytes(@salt)

    hash =
      salt
      |> content(path)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    {salt, Base.encode16(hash, case: :lower)}
  end

  @spec content(binary(), Path.t()) :: Enumerable.t()
  def content(salt, path), do: Stream.concat([salt], File.stream!(path, 1_048_576))

  @doc "The package out of the stream of what is kept."
  @spec unsalted(Enumerable.t()) :: Enumerable.t()
  def unsalted(stream) do
    Stream.transform(stream, @salt, fn
      piece, 0 ->
        {[piece], 0}

      piece, left when byte_size(piece) <= left ->
        {[], left - byte_size(piece)}

      piece, left ->
        {[binary_part(piece, left, byte_size(piece) - left)], 0}
    end)
  end
end
