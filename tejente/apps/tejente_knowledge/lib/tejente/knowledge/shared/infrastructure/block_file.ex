defmodule Tejente.Knowledge.Shared.Infrastructure.BlockFile do
  @moduledoc """
  A file sealed in blocks (CU20, ADR-092): the plaintext is cut in blocks of 1 MiB and each one is
  AES-256-GCM sealed on its own, so a file is written and read with a few blocks in memory.

  After the header (`"TJVB"`, the version and the block size, then whatever the caller adds) comes
  each block as ciphertext and a 16-byte tag. Under a key:

  - the nonce of a block is its index (8 bytes, after 4 zero bytes), so it cannot repeat as long as a key
    seals one file only: the caller gives each file its own random key, or a key derived with a random salt;
  - the associated data is the caller's (what binds the file: its ref, or the upload and the part), the
    index and one byte that says whether the block is the last one. A block moved, repeated, taken
    from another file or whose neighbours are gone does not open, a file that loses its last block does not
    open (the last block that is left was sealed as not last), and neither does one with bytes added.

  The last block is the one that ends the file, so whether a block is the last is known from the size of the
  file when reading, and from `finish/1` when writing; an empty file is one empty last block.
  """

  alias Tejente.Knowledge.Shared.Domain.VaultReadError
  alias Tejente.Knowledge.Shared.Infrastructure.VaultSeal

  @block 1_048_576
  @tag 16
  @magic "TJVB"
  @version 1
  @header_size 9

  defstruct [:io, :path, :key, :aad, :write, :hash, buffer: <<>>, index: 0, size: 0]

  @type t :: %__MODULE__{}

  @doc "Bytes of plaintext in a block."
  def block_size, do: @block

  @doc "The header every file starts with."
  def header, do: @magic <> <<@version, @block::32>>

  @doc "Bytes of the header a caller may add after the common one are counted by the caller."
  def header_size, do: @header_size

  @doc "The plaintext size of a file whose header is `header_bytes` long and which is `file_size` bytes."
  @spec plain_size(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def plain_size(file_size, header_bytes) do
    body = file_size - header_bytes
    blocks = max(div(body + @block + @tag - 1, @block + @tag), 1)
    body - blocks * @tag
  end

  @doc """
  Starts a file at `path` (made, if it was not there, and truncated if it was) with `header` already
  written. `write` is `fn io, data -> :ok | {:error, reason} end`.
  """
  @spec create(Path.t(), binary(), binary(), binary(), (term(), iodata() ->
                                                          :ok | {:error, term()})) ::
          {:ok, t()} | {:error, term()}
  def create(path, key, aad, header, write) do
    with {:ok, io} <- :file.open(path, [:write, :raw, :binary]) do
      writer = %__MODULE__{
        io: io,
        path: path,
        key: key,
        aad: aad,
        write: write,
        hash: :crypto.hash_init(:sha256)
      }

      case write.(io, header) do
        :ok ->
          {:ok, writer}

        {:error, reason} ->
          abort(writer)
          {:error, reason}
      end
    end
  end

  @doc "Adds plaintext. A block is sealed only when more than a block is held, so the last one is still open."
  @spec write(t(), binary()) :: {:ok, t()} | {:error, term()}
  def write(%__MODULE__{} = file, data) do
    file = %{
      file
      | buffer: file.buffer <> data,
        hash: :crypto.hash_update(file.hash, data),
        size: file.size + byte_size(data)
    }

    flush(file)
  end

  defp flush(%{buffer: <<block::binary-size(@block), rest::binary>>} = file) when rest != <<>> do
    case file.write.(file.io, seal(file, block, false)) do
      :ok -> flush(%{file | buffer: rest, index: file.index + 1})
      {:error, _} = error -> error
    end
  end

  defp flush(file), do: {:ok, file}

  @doc "Seals the rest as the last block and closes the file: the plaintext size and its sha256 (hex)."
  @spec finish(t()) :: {:ok, %{size: non_neg_integer(), sha256: String.t()}} | {:error, term()}
  def finish(%__MODULE__{} = file) do
    result = file.write.(file.io, seal(file, file.buffer, true))
    :file.close(file.io)

    case result do
      :ok ->
        {:ok,
         %{
           size: file.size,
           sha256: file.hash |> :crypto.hash_final() |> Base.encode16(case: :lower)
         }}

      {:error, _} = error ->
        File.rm(file.path)
        error
    end
  end

  @doc "Closes the file and removes it."
  @spec abort(t()) :: :ok
  def abort(%__MODULE__{} = file) do
    :file.close(file.io)
    File.rm(file.path)
    :ok
  end

  @doc """
  The plaintext of the file as a stream of blocks, opened as it is read. `header_bytes` are skipped (the
  caller has checked them). A block that does not open, or a file that cannot be read, raises `VaultReadError`
  naming `label`.
  """
  @spec stream(Path.t(), binary(), binary(), non_neg_integer(), String.t()) :: Enumerable.t()
  def stream(path, key, aad, header_bytes, label) do
    Stream.resource(
      fn -> start_reading(path, header_bytes, label) end,
      fn
        {:end, _io} = ended ->
          {:halt, ended}

        {io, index, offset, total} ->
          left = total - offset
          last? = left <= @block + @tag
          want = if last?, do: left, else: @block + @tag

          with true <- want >= @tag,
               {:ok, sealed} when byte_size(sealed) == want <- :file.read(io, want),
               plain when is_binary(plain) <- open_block(key, aad, index, last?, sealed) do
            {[plain], if(last?, do: {:end, io}, else: {io, index + 1, offset + want, total})}
          else
            {:error, reason} -> VaultSeal.read_failed!(label, reason)
            _ -> raise VaultReadError, label: label, reason: :cannot_open
          end
      end,
      fn
        {:end, io} -> :file.close(io)
        {io, _, _, _} -> :file.close(io)
      end
    )
  end

  defp start_reading(path, header_bytes, label) do
    with {:ok, %{size: total}} <- File.stat(path),
         {:ok, io} <- :file.open(path, [:read, :raw, :binary, :read_ahead]) do
      case :file.position(io, header_bytes) do
        {:ok, _} ->
          {io, 0, header_bytes, total}

        {:error, reason} ->
          :file.close(io)
          VaultSeal.read_failed!(label, reason)
      end
    else
      {:error, reason} -> VaultSeal.read_failed!(label, reason)
    end
  end

  defp seal(file, plain, last?),
    do: seal_block(file.key, file.aad, file.index, last?, plain)

  @doc "Block `index` of a file, sealed: its ciphertext and its tag."
  @spec seal_block(binary(), binary(), non_neg_integer(), boolean(), binary()) :: iodata()
  def seal_block(key, aad, index, last?, plain) do
    {cipher, tag} =
      :crypto.crypto_one_time_aead(
        :aes_256_gcm,
        key,
        nonce(index),
        plain,
        data(aad, index, last?),
        true
      )

    [cipher, tag]
  end

  @doc "The plaintext of a sealed block, or `:error` when it is not block `index` of that file."
  @spec open_block(binary(), binary(), non_neg_integer(), boolean(), binary()) ::
          binary() | :error
  def open_block(key, aad, index, last?, sealed) when byte_size(sealed) >= @tag do
    size = byte_size(sealed) - @tag
    cipher = binary_part(sealed, 0, size)
    tag = binary_part(sealed, size, @tag)

    :crypto.crypto_one_time_aead(
      :aes_256_gcm,
      key,
      nonce(index),
      cipher,
      data(aad, index, last?),
      tag,
      false
    )
  end

  def open_block(_key, _aad, _index, _last?, _sealed), do: :error

  defp nonce(index), do: <<0::32, index::64>>
  defp data(aad, index, last?), do: [aad, <<index::64, if(last?, do: 1, else: 0)>>]
end
