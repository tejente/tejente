defmodule Tejente.Knowledge.Shared.Infrastructure.S3Vault do
  @moduledoc """
  The vault with its files in an S3 bucket (AD7, AD8, ADR-102). The encryption is that of the disk vault
  (`DiskVault`, `VaultSeal`, `BlockFile`): the bucket only ever receives ciphertext, under object keys that say
  nothing of the content. The record of each file, with its wrapped key, is a row of Postgres (`Records`).

  - `shred` and `purge` are database work only, part of the caller's transaction: a rollback destroys
    nothing. The objects are removed later (`remove_pending/1`, run by `Cleaner`).
  - No writer locks another: each seals to an object of its own, the first record stays and the objects of
    the rest are removed.
  - S3 is never called inside a unit of work (`put` and `put_stream` refuse to).
  - A file sent as a stream goes in a multipart upload with one part in memory (`part_bytes`, 8 MiB).

  The parts of uploads stay on local disk, as the disk vault keeps them, so its configuration
  (`dir`, `key`) is needed too. `config :tejente_knowledge, #{inspect(__MODULE__)}, s3: %S3.Config{}`.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Vault

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{BlockFile, DiskVault, S3, Sql, VaultSeal}
  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault.Records

  require Logger

  @ref ~r/^vault_[0-9a-f]{64}$/
  @blocks "blocks-v1"
  @block 1_048_576
  @tag 16
  @max_whole 25_000_000
  # an upload not recorded nor heard of for this long is given up
  @upload_seconds 3600
  # blocks fetched by each request when a file is read as a stream
  @fetch 4

  @impl true
  def put(scope, content, meta) do
    outside_unit_of_work!(scope)
    hash = :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)
    ref = "vault_" <> hash

    if Records.touch(scope, ref, meta),
      do: {:ok, stored(ref)},
      else: put_new(scope, ref, content, meta)
  end

  defp put_new(scope, ref, content, meta) do
    {file, key} = new_file(scope, ref)
    :ok = Records.start_upload(scope, file.object_key, until())
    sealed = VaultSeal.seal(content, key, ref)

    case S3.put(config(), file.object_key, sealed) do
      :ok ->
        commit(scope, ref, Map.merge(file, %{format: nil, size: byte_size(content)}), meta)

      {:error, reason} ->
        _ = Records.abandon(scope, file.object_key, nil)
        {:error, reason(reason)}
    end
  end

  @impl true
  def put_stream(scope, source, meta, fingerprint) do
    with {:ok, hash} <- hash_of(fingerprint) do
      outside_unit_of_work!(scope)
      ref = "vault_" <> hash
      {file, key} = new_file(scope, ref)
      :ok = Records.start_upload(scope, file.object_key, until())

      state = %{
        scope: scope,
        config: config(),
        object_key: file.object_key,
        key: key,
        aad: VaultSeal.object_aad(ref),
        plain: <<>>,
        sealed: [BlockFile.header()],
        sealed_size: BlockFile.header_size(),
        index: 0,
        size: 0,
        hash: :crypto.hash_init(:sha256),
        upload: nil,
        parts: []
      }

      case send_stream(state, source, hash) do
        {:ok, size} ->
          commit(scope, ref, Map.merge(file, %{format: @blocks, size: size}), meta)

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  # What the source gives, sealed and sent: its size. Nothing is left of it when it fails, when it is not what
  # was announced or when the source raises.
  defp send_stream(state, source, hash) do
    result =
      Enum.reduce_while(source, {:ok, state}, fn data, {:ok, state} ->
        case add(state, data) do
          {:ok, state} -> {:cont, {:ok, state}}
          {:error, reason, state} -> {:halt, {:error, reason, state}}
        end
      end)

    case result do
      {:ok, state} -> finish(state, hash)
      {:error, reason, state} -> give_up(state, reason(reason))
    end
  catch
    # `state` is the one of the start here: the queue knows the multipart upload, if one was begun
    kind, error ->
      upload = Records.abandon(state.scope, state.object_key, nil)
      _ = upload && S3.abort_multipart(state.config, state.object_key, upload)
      :erlang.raise(kind, error, __STACKTRACE__)
  end

  defp add(state, data) do
    seal_full(%{
      state
      | plain: state.plain <> data,
        hash: :crypto.hash_update(state.hash, data),
        size: state.size + byte_size(data)
    })
  end

  # A block is sealed only when more than a block is held, so the last one is still open (as `BlockFile`).
  defp seal_full(%{plain: <<block::binary-size(@block), rest::binary>>} = state)
       when rest != <<>> do
    state = seal_one(%{state | plain: rest}, block, false)

    if state.sealed_size >= state.config.part_bytes do
      case send_part(state) do
        {:ok, state} -> seal_full(state)
        error -> error
      end
    else
      seal_full(state)
    end
  end

  defp seal_full(state), do: {:ok, state}

  defp seal_one(state, plain, last?) do
    sealed = BlockFile.seal_block(state.key, state.aad, state.index, last?, plain)

    %{
      state
      | sealed: [state.sealed, sealed],
        sealed_size: state.sealed_size + byte_size(plain) + @tag,
        index: state.index + 1
    }
  end

  defp send_part(%{upload: nil} = state) do
    case S3.create_multipart(state.config, state.object_key) do
      {:ok, upload} ->
        send_part(%{state | upload: upload})

      {:error, reason} ->
        {:error, reason, state}
    end
  end

  defp send_part(state) do
    number = length(state.parts) + 1

    # before sending: the queue knows the upload, and the job does not take what is still moving
    with true <- goes_on(state),
         {:ok, etag} <-
           S3.upload_part(
             state.config,
             state.object_key,
             state.upload,
             number,
             IO.iodata_to_binary(state.sealed)
           ) do
      {:ok, %{state | parts: [{number, etag} | state.parts], sealed: [], sealed_size: 0}}
    else
      false -> {:error, :upload_expired, state}
      {:error, reason} -> {:error, reason, state}
    end
  end

  defp goes_on(state),
    do: Records.upload_goes_on(state.scope, state.object_key, state.upload, until())

  defp finish(state, hash) do
    if Base.encode16(:crypto.hash_final(state.hash), case: :lower) != hash do
      give_up(state, :hash_mismatch)
    else
      state = seal_one(state, state.plain, true)

      case send_last(state) do
        :ok -> {:ok, state.size}
        {:error, reason, state} -> give_up(state, reason(reason))
      end
    end
  end

  # A file that never filled a part is one plain request.
  defp send_last(%{upload: nil} = state) do
    with {:error, reason} <-
           S3.put(state.config, state.object_key, IO.iodata_to_binary(state.sealed)),
         do: {:error, reason, state}
  end

  defp send_last(state) do
    with {:ok, state} <- send_part(state),
         :ok <-
           S3.complete_multipart(
             state.config,
             state.object_key,
             state.upload,
             Enum.reverse(state.parts)
           ) do
      :ok
    else
      {:error, reason, state} -> {:error, reason, state}
      {:error, reason} -> {:error, reason, state}
    end
  end

  defp give_up(state, reason) do
    _ = state.upload && S3.abort_multipart(state.config, state.object_key, state.upload)
    _ = Records.abandon(state.scope, state.object_key, state.upload)
    {:error, reason}
  end

  defp commit(scope, ref, file, meta) do
    with :ok <- Records.commit(scope, ref, file, meta), do: {:ok, stored(ref)}
  end

  @impl true
  def get(scope, ref) do
    case find(scope, ref) do
      nil -> nil
      record -> whole(scope, ref, record)
    end
  end

  # As the disk: a file of blocks is read whole only up to what a caller that wants it whole may hold.
  defp whole(scope, ref, %{format: @blocks, size: size} = record) do
    if size <= max_whole() do
      stream = stream(scope, ref, record, &throw({:unavailable, &1}))
      %{content: Enum.join(stream), meta: public(ref, record)}
    end
  catch
    {:unavailable, reason} -> unavailable(ref, reason)
  end

  defp whole(scope, ref, record) do
    case S3.get(config(), record.object_key) do
      {:ok, 200, _, sealed} ->
        %{
          content: VaultSeal.open(sealed, file_key(scope, ref, record), ref),
          meta: public(ref, record)
        }

      {:error, reason} ->
        unavailable(ref, reason)
    end
  end

  defp unavailable(ref, why) do
    Logger.warning("vault file #{ref} could not be fetched from S3: #{inspect(why)}")
    nil
  end

  @impl true
  def open(scope, ref) do
    case find(scope, ref) do
      nil ->
        nil

      record ->
        %{stream: lazy(scope, ref, record), size: record.size, meta: public(ref, record)}
    end
  end

  # the content of a file as it is read: nothing is fetched before
  defp lazy(scope, ref, %{format: @blocks} = record),
    do: stream(scope, ref, record, fn _ -> VaultSeal.cannot_open(ref) end)

  defp lazy(scope, ref, record), do: Stream.map([:file], fn _ -> single(scope, ref, record) end)

  defp single(scope, ref, record) do
    case S3.get(config(), record.object_key) do
      {:ok, 200, _, sealed} -> VaultSeal.open(sealed, file_key(scope, ref, record), ref)
      {:error, _} -> VaultSeal.cannot_open(ref)
    end
  end

  # The blocks of a file, a few per request, each checked as `BlockFile` checks them. The record gives the
  # size, so the object is known to be neither cut nor longer than it was. `failed` is what an object that
  # cannot be fetched does.
  defp stream(scope, ref, record, failed) do
    key = file_key(scope, ref, record)
    aad = VaultSeal.object_aad(ref)
    blocks = max(div(record.size + @block - 1, @block), 1)
    total = BlockFile.header_size() + record.size + blocks * @tag
    config = config()

    open_one = &open_block!(key, aad, blocks, ref, &1)

    0..(blocks - 1)//@fetch
    |> Stream.flat_map(fn first ->
      last = min(first + @fetch, blocks)
      sealed = fetch(config, record.object_key, first, last, total, failed, ref)
      Enum.map(sealed, open_one)
    end)
  end

  defp open_block!(key, aad, blocks, ref, {index, sealed}) do
    case BlockFile.open_block(key, aad, index, index == blocks - 1, sealed) do
      :error -> VaultSeal.cannot_open(ref)
      plain -> plain
    end
  end

  # The sealed blocks `first..last - 1`, the header checked with the first one.
  defp fetch(config, object_key, first, last, total, failed, ref) do
    from = if first == 0, do: 0, else: offset(first)
    to = min(offset(last), total) - 1

    with {:ok, status, headers, body} <- S3.get(config, object_key, from..to),
         true <- byte_size(body) == to - from + 1,
         true <- whole_size?(status, headers, total),
         {:ok, body} <- after_header(body, first) do
      split(body, first, last)
    else
      {:error, reason} -> failed.(reason)
      _ -> VaultSeal.cannot_open(ref)
    end
  end

  defp offset(index), do: BlockFile.header_size() + index * (@block + @tag)

  defp after_header(body, 0) do
    header = BlockFile.header()

    if String.starts_with?(body, header),
      do: {:ok, binary_part(body, byte_size(header), byte_size(body) - byte_size(header))},
      else: :altered
  end

  defp after_header(body, _first), do: {:ok, body}

  defp whole_size?(206, %{"content-range" => range}, total),
    do: String.ends_with?(range, "/#{total}")

  # a server that answers the whole object: the length was already checked
  defp whole_size?(200, _headers, _total), do: true
  defp whole_size?(_, _, _), do: false

  defp split(body, index, last) when index == last - 1, do: [{index, body}]

  defp split(<<sealed::binary-size(@block + @tag), rest::binary>>, index, last),
    do: [{index, sealed} | split(rest, index + 1, last)]

  @impl true
  def exists?(scope, ref), do: find(scope, ref) != nil

  @impl true
  def shred(scope, ref) do
    if ref_ok?(ref), do: Records.shred(scope, ref), else: :ok
  end

  @impl true
  def list_expired(scope, now), do: Records.expired(scope, now)

  @impl true
  def purge(scope) do
    :ok = Records.forget_network(scope.network_id)
    # the parts of uploads, and whatever the network had on disk before the vault moved to S3
    DiskVault.purge(scope)
  end

  @doc """
  Removes from the bucket what is queued and due at `now`, of every network, deleted ones too. What cannot be
  removed stays queued and is tried again later.
  """
  @spec remove_pending(DateTime.t()) :: :ok
  def remove_pending(now \\ DateTime.utc_now()) do
    config = config()

    now
    |> Records.networks_due()
    |> Enum.each(&remove_of(config, Scope.new(&1), now))
  end

  # what is taken leaves what is due (removed, or leased for later), so this ends
  defp remove_of(config, scope, now) do
    case Records.take_due(scope, now) do
      [] ->
        :ok

      taken ->
        Enum.each(taken, &remove(config, scope, &1))
        remove_of(config, scope, now)
    end
  end

  defp remove(config, scope, {object_key, upload_id}) do
    with :ok <- abort(config, object_key, upload_id),
         :ok <- S3.delete(config, object_key) do
      Records.removed(scope, object_key)
    else
      {:error, reason} ->
        Logger.warning(
          "an object of network #{scope.network_id} could not be removed from S3: " <>
            inspect(reason)
        )
    end
  end

  defp abort(_config, _object_key, nil), do: :ok
  defp abort(config, object_key, upload_id), do: S3.abort_multipart(config, object_key, upload_id)

  # -- parts of a file that is being sent: on local disk --------------------------------

  @impl true
  defdelegate stage_open(scope, upload, number), to: DiskVault
  @impl true
  defdelegate stage_write(handle, data), to: DiskVault
  @impl true
  defdelegate stage_close(handle), to: DiskVault
  @impl true
  defdelegate stage_abort(handle), to: DiskVault
  @impl true
  defdelegate stage_parts(scope, upload), to: DiskVault
  @impl true
  defdelegate stage_stream(scope, upload, number), to: DiskVault
  @impl true
  defdelegate stage_drop(scope, upload), to: DiskVault
  @impl true
  defdelegate stage_sweep(scope, older_than), to: DiskVault

  # -- helpers -----------------------------------------------------------------------

  defp find(scope, ref), do: if(ref_ok?(ref), do: Records.find(scope, ref))

  defp ref_ok?(ref), do: is_binary(ref) and Regex.match?(@ref, ref)

  # A file to be written: its own key, wrapped, and an object of its own, named at random.
  defp new_file(scope, ref) do
    key = :crypto.strong_rand_bytes(32)
    prefix = config().prefix
    name = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
    object_key = Path.join(Enum.reject([prefix, scope.network_id, name], &(&1 == "")))

    {%{object_key: object_key, wrapped_key: VaultSeal.seal(key, network_key(scope), ref)}, key}
  end

  defp file_key(scope, ref, record),
    do: VaultSeal.open(record.wrapped_key, network_key(scope), ref)

  defp network_key(scope),
    do:
      VaultSeal.network_key(
        Application.fetch_env!(:tejente_knowledge, DiskVault)[:key],
        scope.network_id
      )

  defp stored(ref),
    do: %{ref: ref, fingerprint: "sha256:" <> String.replace_prefix(ref, "vault_", "")}

  defp public(ref, record) do
    record
    |> Map.take([:name, :media_type, :area, :visibility, :retain_until])
    |> Map.put(:fingerprint, stored(ref).fingerprint)
  end

  defp hash_of("sha256:" <> hash) when byte_size(hash) == 64 do
    if hash =~ ~r/^[0-9a-f]{64}$/, do: {:ok, hash}, else: {:error, :invalid_fingerprint}
  end

  defp hash_of(_), do: {:error, :invalid_fingerprint}

  defp reason({:s3, 507, _}), do: :no_space
  defp reason(other), do: other

  defp outside_unit_of_work!(%Scope{network_id: network}) do
    if Sql.in_unit_of_work?(network),
      do: raise(ArgumentError, "S3 is not called inside a unit of work: it would hold its locks")
  end

  defp until, do: DateTime.add(DateTime.utc_now(), @upload_seconds)

  defp config, do: Keyword.fetch!(Application.fetch_env!(:tejente_knowledge, __MODULE__), :s3)

  defp max_whole,
    do: Application.get_env(:tejente_knowledge, DiskVault, [])[:max_whole_bytes] || @max_whole
end
