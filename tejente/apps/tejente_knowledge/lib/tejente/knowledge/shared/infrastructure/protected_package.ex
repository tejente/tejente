defmodule Tejente.Knowledge.Shared.Infrastructure.ProtectedPackage do
  @moduledoc """
  The file of an export protected with a password (ADR-160): the zip of the package sealed in the blocks of
  `BlockFile` (AES-256-GCM, each one bound to its place and to whether it is the last).

      0   4  "TJNP"
      4   1  version of this layout, 1
      5   1  derivation of the key, 1 = PBKDF2-HMAC-SHA256
      6   4  iterations, unsigned big endian
      10 16  salt of the password
      26 16  salt of this file
      42  4  bytes of a block of plaintext, 1048576
      46 32  check of the password
      78     blocks: ciphertext of up to 1 MiB and a tag of 16 bytes

  With `master = PBKDF2(password, salt of the password)`, the check is `HMAC(master, check label)` and the key of
  the file `HMAC(master, file label <> salt of this file)`, so writing a file again never repeats a nonce under a
  key. The 78 bytes of the header are the associated data of every block.

  The cost of a file is bounded both ways before anything is derived (NI26).
  `config :tejente_knowledge, #{inspect(__MODULE__)}, iterations: 600_000, min_iterations: 600_000,
  max_iterations: 5_000_000`.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.PackageSeal

  alias Tejente.Knowledge.Shared.Domain.PackagePassword
  alias Tejente.Knowledge.Shared.Infrastructure.BlockFile

  @magic "TJNP"
  @version 1
  @pbkdf2_sha256 1
  @kdf "pbkdf2-sha256"
  @header 78
  @block 1_048_576
  @tag 16
  # OWASP for PBKDF2-HMAC-SHA256
  @iterations 600_000
  @max_iterations 5_000_000
  @check_label "tejente-protected-package:check:v1"
  @file_label "tejente-protected-package:file:v1"
  @instance_label "tejente-protected-package:instance:v1"

  @impl true
  def header_bytes, do: @header

  @impl true
  def protected?(<<@magic, _::binary>>), do: true
  def protected?(_), do: false

  @impl true
  def header(
        <<@magic, version, kdf, iterations::32, salt::binary-16, file_salt::binary-16, block::32,
          check::binary-32, _::binary>> = bytes
      ) do
    cond do
      version != @version or kdf != @pbkdf2_sha256 or block != @block ->
        {:error, :unsupported}

      iterations < cost(:min_iterations, @iterations) or
          iterations > cost(:max_iterations, @max_iterations) ->
        {:error, :cost}

      true ->
        {:ok,
         %{
           iterations: iterations,
           salt: salt,
           file_salt: file_salt,
           check: check,
           bytes: binary_part(bytes, 0, @header)
         }}
    end
  end

  def header(<<@magic, _::binary>>), do: {:error, :damaged}
  def header(_), do: :plain

  @impl true
  def lock(password, context) do
    case PackagePassword.new(password) do
      {:ok, password} ->
        salt = :crypto.strong_rand_bytes(16)
        iterations = cost(:iterations, @iterations)
        {:ok, kept(derive(password, salt, iterations), salt, iterations, context)}

      {:error, reason} ->
        {:error, {:password, reason}}
    end
  end

  @impl true
  def unlock(head, password, context) do
    case header(head) do
      {:ok, header} -> check(header, PackagePassword.typed(password), context)
      :plain -> {:error, :not_protected}
      error -> error
    end
  end

  defp check(_header, {:error, _}, _context), do: {:error, :wrong_password}
  defp check(_header, {:ok, ""}, _context), do: {:error, :wrong_password}

  defp check(header, {:ok, password}, context) do
    master = derive(password, header.salt, header.iterations)

    if :crypto.hash_equals(mac(master, @check_label), header.check),
      do: {:ok, kept(master, header.salt, header.iterations, context)},
      else: {:error, :wrong_password}
  end

  @impl true
  def protect(lock, context, source, target) do
    with {:ok, master} <- master(lock, context) do
      file_salt = :crypto.strong_rand_bytes(16)
      salt = Base.decode64!(lock["salt"])

      head =
        <<@magic, @version, @pbkdf2_sha256, lock["iterations"]::32, salt::binary,
          file_salt::binary, @block::32, mac(master, @check_label)::binary>>

      key = mac(master, [@file_label, file_salt])

      case BlockFile.create(target, key, head, head, &:file.write/2) do
        {:ok, file} -> seal(file, source)
        {:error, reason} -> {:error, {:unwritable, reason}}
      end
    end
  end

  # it holds the content of a network: of its user only, as the rest of the workspace
  defp seal(file, source) do
    _ = File.chmod(file.path, 0o600)

    source
    |> File.stream!(@block)
    |> Enum.reduce_while({:ok, file}, fn piece, {:ok, file} ->
      case BlockFile.write(file, piece) do
        {:ok, file} ->
          {:cont, {:ok, file}}

        {:error, reason} ->
          BlockFile.abort(file)
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, file} ->
        case BlockFile.finish(file) do
          {:ok, _} -> :ok
          {:error, reason} -> {:error, {:unwritable, reason}}
        end

      {:error, reason} ->
        {:error, {:unwritable, reason}}
    end
  end

  @impl true
  def unprotect(lock, context, pieces, target) do
    with {:ok, master} <- master(lock, context),
         {:ok, io} <- :file.open(target, [:write, :raw, :binary]) do
      _ = File.chmod(target, 0o600)

      result =
        try do
          opened(pieces, master, io)
        after
          :file.close(io)
        end

      if result != :ok, do: File.rm(target)
      result
    else
      {:error, :no_key} -> {:error, :no_key}
      {:error, reason} -> {:error, {:unwritable, reason}}
    end
  end

  # A block is opened once more than a block is held, so that what is left at the end is the last one.
  defp opened(pieces, master, io) do
    state =
      Enum.reduce(pieces, %{buffer: <<>>, header: nil, index: 0}, fn piece, state ->
        drain(%{state | buffer: state.buffer <> piece}, master, io)
      end)

    case state do
      %{header: nil, buffer: buffer} ->
        with :plain <- header(buffer), do: {:error, :damaged}

      %{buffer: buffer} when byte_size(buffer) >= @tag ->
        _ = block(state, buffer, true, io)
        :ok

      _ ->
        {:error, :damaged}
    end
  catch
    {__MODULE__, reason} -> {:error, reason}
  end

  defp drain(%{header: nil, buffer: buffer} = state, master, io)
       when byte_size(buffer) >= @header do
    case header(buffer) do
      {:ok, header} ->
        key = mac(master, [@file_label, header.file_salt])
        <<_::binary-size(@header), rest::binary>> = buffer
        drain(%{state | header: {key, header.bytes}, buffer: rest}, master, io)

      :plain ->
        throw({__MODULE__, :damaged})

      {:error, reason} ->
        throw({__MODULE__, reason})
    end
  end

  defp drain(%{header: {_, _}, buffer: buffer} = state, master, io)
       when byte_size(buffer) > @block + @tag do
    <<sealed::binary-size(@block + @tag), rest::binary>> = buffer
    state = block(state, sealed, false, io)
    drain(%{state | buffer: rest}, master, io)
  end

  defp drain(state, _master, _io), do: state

  defp block(%{header: {key, head}, index: index} = state, sealed, last?, io) do
    case BlockFile.open_block(key, head, index, last?, sealed) do
      plain when is_binary(plain) ->
        case :file.write(io, plain) do
          :ok -> %{state | index: index + 1}
          {:error, reason} -> throw({__MODULE__, {:unwritable, reason}})
        end

      :error ->
        throw({__MODULE__, :damaged})
    end
  end

  # -- keys --------------------------------------------------------------------------

  defp derive(password, salt, iterations),
    do: :crypto.pbkdf2_hmac(:sha256, password, salt, iterations, 32)

  defp mac(key, data), do: :crypto.mac(:hmac, :sha256, key, data)

  defp cost(name, default),
    do: :tejente_knowledge |> Application.get_env(__MODULE__, []) |> Keyword.get(name, default)

  defp instance_key do
    :tejente_knowledge
    |> Application.fetch_env!(:event_secret_key)
    |> Base.decode64!()
    |> mac(@instance_label)
  end

  defp kept(master, salt, iterations, context) do
    iv = :crypto.strong_rand_bytes(12)

    {cipher, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, instance_key(), iv, master, context, true)

    %{
      "kdf" => @kdf,
      "iterations" => iterations,
      "salt" => Base.encode64(salt),
      "key" => Base.encode64(iv <> tag <> cipher)
    }
  end

  defp master(%{"key" => sealed}, context) when is_binary(sealed) do
    <<iv::binary-12, tag::binary-16, cipher::binary>> = Base.decode64!(sealed)

    case :crypto.crypto_one_time_aead(
           :aes_256_gcm,
           instance_key(),
           iv,
           cipher,
           context,
           tag,
           false
         ) do
      :error -> {:error, :no_key}
      master -> {:ok, master}
    end
  end

  defp master(_lock, _context), do: {:error, :no_key}
end
