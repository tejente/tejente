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

  The parts of uploads are objects of the bucket too (AD9, ADR-105), so any server can receive one or
  complete the file; `Parts` holds where each one is. A part is sealed with a new salt and key into a local
  temporary file while it arrives (`Scratch`), sent from there a piece at a time and the file removed. The
  master key is the one of `DiskVault`'s configuration (`key`); its `dir` is not needed.

  `config :tejente_knowledge, #{inspect(__MODULE__)}, s3: %S3.Config{}`; optional `scratch:` (the folder
  of the temporary files).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Vault

  alias Tejente.Knowledge.Shared.Domain.{Scope, VaultReadError}
  alias Tejente.Knowledge.Shared.Infrastructure.{BlockFile, DiskVault, S3, Sql, VaultSeal}
  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault.{Parts, Records, Scratch}
  alias Tejente.Shared.ReadGroup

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
  @upload ~r/^[A-Za-z0-9_-]{16,64}$/
  @salt 16
  # how often a part that is arriving says that its upload is being written
  @touch_ms 30_000
  # uploads removed by one pass of the sweep
  @sweep_batch 100
  # batches of objects a run of the cleaner takes of a network
  @batches 50

  @impl true
  def put(scope, content, meta) do
    ReadGroup.external!("the vault")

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
    ReadGroup.external!("the vault")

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
    ReadGroup.external!("the vault")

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
    {:unavailable, reason} -> unavailable(scope, ref, reason)
  end

  defp whole(scope, ref, record) do
    case S3.get(config(), record.object_key) do
      {:ok, 200, _, sealed} ->
        %{
          content: VaultSeal.open(sealed, file_key(scope, ref, record), ref),
          meta: public(ref, record)
        }

      {:error, reason} ->
        unavailable(scope, ref, reason)
    end
  end

  defp unavailable(scope, ref, why) do
    log_not_fetched(scope, ref, why)
    nil
  end

  # CU36: the same fields as every other line, with what S3 answered after them
  defp log_not_fetched(scope, label, why),
    do:
      Logger.warning(
        "vault file #{label} of network #{scope.network_id} cannot be read: " <>
          "#{not_fetched_reason(why)} (S3: #{inspect(why)})"
      )

  defp not_fetched_reason({:s3, 404, _}), do: :cannot_open
  defp not_fetched_reason(_), do: :unavailable

  @impl true
  def open(scope, ref) do
    ReadGroup.external!("the vault")

    case find(scope, ref) do
      nil ->
        nil

      record ->
        %{stream: lazy(scope, ref, record), size: record.size, meta: public(ref, record)}
    end
  end

  # the content of a file as it is read: nothing is fetched before
  defp lazy(scope, ref, %{format: @blocks} = record),
    do: stream(scope, ref, record, &not_fetched(&1, scope, ref))

  defp lazy(scope, ref, record), do: Stream.map([:file], fn _ -> single(scope, ref, record) end)

  defp single(scope, ref, record) do
    case S3.get(config(), record.object_key) do
      {:ok, 200, _, sealed} -> VaultSeal.open(sealed, file_key(scope, ref, record), ref)
      {:error, reason} -> not_fetched(reason, scope, ref)
    end
  end

  # A stream raises that it cannot open either way. When the server does not answer, the line that says so
  # is written here (CU36).
  defp not_fetched({:s3, 404, _}, _scope, ref), do: VaultSeal.cannot_open(ref)

  defp not_fetched(why, scope, ref) do
    log_not_fetched(scope, ref, why)
    raise VaultReadError, label: ref, reason: :cannot_open, logged: true
  end

  # The blocks of a file, a few per request, each checked as `BlockFile` checks them. The record gives the
  # size, so the object is known to be neither cut nor longer than it was. `failed` is what an object that
  # cannot be fetched does.
  defp stream(scope, ref, record, failed) do
    blocks(%{
      object_key: record.object_key,
      size: record.size,
      header: BlockFile.header(),
      key: file_key(scope, ref, record),
      aad: VaultSeal.object_aad(ref),
      cannot_open: fn -> VaultSeal.cannot_open(ref) end,
      failed: failed
    })
  end

  # The plaintext of an object sealed in blocks. `file` says where it is, what it starts with and how it
  # opens.
  defp blocks(file) do
    count = max(div(file.size + @block - 1, @block), 1)

    file =
      Map.merge(file, %{
        blocks: count,
        total: byte_size(file.header) + file.size + count * @tag,
        config: config()
      })

    0..(count - 1)//@fetch
    |> Stream.flat_map(fn first ->
      last = min(first + @fetch, count)
      Enum.map(fetch(file, first, last), &open_block!(file, &1))
    end)
  end

  defp open_block!(file, {index, sealed}) do
    case BlockFile.open_block(file.key, file.aad, index, index == file.blocks - 1, sealed) do
      :error -> file.cannot_open.()
      plain -> plain
    end
  end

  # The sealed blocks `first..last - 1`, the header checked with the first one.
  defp fetch(file, first, last) do
    from = if first == 0, do: 0, else: offset(file, first)
    to = min(offset(file, last), file.total) - 1

    with {:ok, status, headers, body} <- S3.get(file.config, file.object_key, from..to),
         true <- byte_size(body) == to - from + 1,
         true <- whole_size?(status, headers, file.total),
         {:ok, body} <- after_header(body, file.header, first) do
      split(body, first, last)
    else
      {:error, reason} -> file.failed.(reason)
      _ -> file.cannot_open.()
    end
  end

  defp offset(file, index), do: byte_size(file.header) + index * (@block + @tag)

  defp after_header(body, header, 0) do
    if String.starts_with?(body, header),
      do: {:ok, binary_part(body, byte_size(header), byte_size(body) - byte_size(header))},
      else: :altered
  end

  defp after_header(body, _header, _first), do: {:ok, body}

  defp whole_size?(206, %{"content-range" => range}, total),
    do: String.ends_with?(range, "/#{total}")

  # a server that answers the whole object: the length was already checked
  defp whole_size?(200, _headers, _total), do: true
  defp whole_size?(_, _, _), do: false

  defp split(body, index, last) when index == last - 1, do: [{index, body}]

  defp split(<<sealed::binary-size(@block + @tag), rest::binary>>, index, last),
    do: [{index, sealed} | split(rest, index + 1, last)]

  @doc """
  Whether the object of `record` opens with the content of `ref`: read back from the bucket, a few blocks at a
  time, and compared by its sha256 (AD10, AD13).
  """
  @spec verify(Scope.t(), String.t(), map()) :: :ok | {:error, term()}
  def verify(scope, ref, record) do
    if key_opens?(scope, ref, record),
      do: verify_content(scope, ref, record),
      else: {:error, :wrong_key}
  end

  # apart from the content: a wrong master key would look like every object being damaged
  defp key_opens?(scope, ref, record) do
    _ = file_key(scope, ref, record)
    true
  rescue
    _ -> false
  end

  defp verify_content(scope, "vault_" <> hash = ref, record) do
    digest =
      scope
      |> checked_content(ref, record)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    if Base.encode16(digest, case: :lower) == hash, do: :ok, else: {:error, :cannot_open}
  rescue
    _ -> {:error, :cannot_open}
  catch
    {:unavailable, reason} -> {:error, reason}
  end

  defp checked_content(scope, ref, %{format: @blocks} = record),
    do: stream(scope, ref, record, &throw({:unavailable, &1}))

  defp checked_content(scope, ref, record) do
    case S3.get(config(), record.object_key) do
      {:ok, 200, _, sealed} -> [VaultSeal.open(sealed, file_key(scope, ref, record), ref)]
      {:error, reason} -> throw({:unavailable, reason})
    end
  end

  @doc "A name for a new object of the network, which says nothing of what it holds."
  @spec new_object_key(Scope.t()) :: String.t()
  def new_object_key(scope) do
    name = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
    Path.join(Enum.reject([config().prefix, scope.network_id, name], &(&1 == "")))
  end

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
    # whatever the network had on disk before the vault moved to S3, if there is a folder of it
    if Application.get_env(:tejente_knowledge, DiskVault, [])[:dir],
      do: DiskVault.purge(scope),
      else: :ok
  end

  @impl true
  def flush(scope), do: remove_of(config(), scope, DateTime.utc_now(), @batches)

  @doc """
  Removes from the bucket what is queued and due at `now`, of every network, deleted ones too. What cannot be
  removed stays queued and is tried again later.
  """
  @spec remove_pending(DateTime.t()) :: :ok
  def remove_pending(now \\ DateTime.utc_now()) do
    config = config()

    # what should not exist, found by the same job
    for network <- Parts.networks_with_orphans(@batches),
        do: Parts.remove_orphans(Scope.new(network), @sweep_batch)

    now
    |> Records.networks_due()
    |> Enum.each(&remove_of(config, Scope.new(&1), now, @batches))
  end

  # what is taken leaves what is due (removed, or leased for later); what a run leaves, the next one takes
  defp remove_of(_config, _scope, _now, 0), do: :ok

  defp remove_of(config, scope, now, batches) do
    case Records.take_due(scope, now) do
      [] ->
        :ok

      taken ->
        Enum.each(taken, &remove(config, scope, &1))
        remove_of(config, scope, now, batches - 1)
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

  # -- parts of a file that is being sent: in the bucket (AD9) ---------------------------

  @impl true
  def stage_open(scope, upload, number) when is_integer(number) and number > 0 do
    if Regex.match?(@upload, upload) do
      salt = :crypto.strong_rand_bytes(@salt)
      path = Scratch.reserve(scratch_dir())

      key = VaultSeal.stage_key(network_key(scope), upload, number, salt)
      aad = VaultSeal.stage_aad(upload, number)

      case BlockFile.create(path, key, aad, BlockFile.header() <> salt, writer()) do
        {:ok, file} ->
          File.chmod!(path, 0o600)

          announced(%{
            object_key: new_object_key(scope),
            scope: scope,
            upload: upload,
            number: number,
            salt: salt,
            file: file,
            touched: now_ms()
          })

        {:error, reason} ->
          :ok = Scratch.release(path)
          {:error, disk_reason(reason)}
      end
    else
      {:error, :invalid_upload}
    end
  end

  # before anything of it can be in the bucket
  defp announced(%{file: file} = handle) do
    case Parts.announce(handle.scope, handle.upload, handle.object_key, until()) do
      :ok ->
        {:ok, handle}

      {:error, _} = refused ->
        BlockFile.abort(file)
        :ok = Scratch.release(file.path)
        refused
    end
  end

  @impl true
  def stage_write(%{file: file} = handle, data) do
    case BlockFile.write(file, data) do
      {:ok, file} -> {:ok, still_writing(%{handle | file: file})}
      {:error, reason} -> {:error, disk_reason(reason)}
    end
  end

  # a part may take long to arrive: the sweep must not take the parts already there meanwhile, nor the job
  # the announcement. When the announcement is gone, `stage_close` refuses the part.
  defp still_writing(handle) do
    if now_ms() - handle.touched >= @touch_ms do
      _ = Parts.goes_on(handle.scope, handle.upload, handle.object_key, until())
      %{handle | touched: now_ms()}
    else
      handle
    end
  end

  @impl true
  def stage_close(%{file: file, scope: scope} = handle) do
    case BlockFile.finish(file) do
      {:ok, info} ->
        with :ok <- send_staged(scope, handle, info.size), do: {:ok, info}

      {:error, reason} ->
        _ = Records.abandon(scope, handle.object_key, nil)
        {:error, disk_reason(reason)}
    end
  after
    Scratch.release(file.path)
  end

  # sent and recorded; it was announced when it was opened
  defp send_staged(scope, %{object_key: object_key} = handle, size) do
    outside_unit_of_work!(scope)
    part = %{object_key: object_key, salt: handle.salt, size: size}

    with true <- Parts.goes_on(scope, handle.upload, object_key, until()),
         :ok <- S3.put_file(config(), object_key, handle.file.path),
         :ok <- Parts.commit(scope, handle.upload, handle.number, part) do
      :ok
    else
      false ->
        _ = Records.abandon(scope, object_key, nil)
        {:error, :upload_expired}

      {:error, reason} ->
        _ = Records.abandon(scope, object_key, nil)
        {:error, reason(reason)}
    end
  end

  @impl true
  def stage_abort(%{file: file} = handle) do
    BlockFile.abort(file)
    Scratch.release(file.path)
    _ = Records.abandon(handle.scope, handle.object_key, nil)
    :ok
  end

  @impl true
  def stage_parts(scope, upload) do
    if Regex.match?(@upload, upload) do
      # whoever asks is completing the file: the sweep leaves it from here on
      :ok = Parts.touch(scope, upload)
      Parts.sizes(scope, upload)
    else
      %{}
    end
  end

  # Where the part is, is read when it is read: the version there is then, whole.
  @impl true
  def stage_stream(scope, upload, number) do
    Stream.flat_map([number], fn number ->
      label = "upload #{upload} part #{number}"
      cannot_open = fn -> VaultSeal.cannot_open(label) end

      case Parts.find(scope, upload, number) do
        nil ->
          cannot_open.()

        part ->
          blocks(%{
            object_key: part.object_key,
            size: part.size,
            header: BlockFile.header() <> part.salt,
            key: VaultSeal.stage_key(network_key(scope), upload, number, part.salt),
            aad: VaultSeal.stage_aad(upload, number),
            cannot_open: cannot_open,
            failed: &part_failed(&1, scope, label, cannot_open)
          })
      end
    end)
  end

  # an object that is not there cannot be opened; a server that does not answer is to be asked again
  defp part_failed({:s3, 404, _}, _scope, _label, cannot_open), do: cannot_open.()

  defp part_failed(reason, scope, label, _cannot_open) do
    log_not_fetched(scope, label, reason)
    raise VaultReadError, label: label, reason: :unavailable, logged: true
  end

  @impl true
  def stage_bind(scope, upload, document_id), do: Parts.bind(scope, upload, document_id)

  @impl true
  def stage_drop(scope, upload), do: Parts.drop(scope, upload)

  @impl true
  def stage_drop_document(scope, document_id), do: Parts.drop_document(scope, document_id)

  # The age is measured by the database: only the distance from the time of this server to `older_than` is
  # used, so its clock does not count.
  @impl true
  def stage_sweep(scope, older_than) do
    seconds = DateTime.diff(DateTime.utc_now(), older_than)
    Parts.sweep(scope, seconds, @sweep_batch)
  end

  # -- helpers -----------------------------------------------------------------------

  defp find(scope, ref), do: if(ref_ok?(ref), do: Records.find(scope, ref))

  defp ref_ok?(ref), do: is_binary(ref) and Regex.match?(@ref, ref)

  # A file to be written: its own key, wrapped, and an object of its own, named at random.
  defp new_file(scope, ref) do
    key = :crypto.strong_rand_bytes(32)
    wrapped = VaultSeal.seal(key, network_key(scope), ref)

    {%{object_key: new_object_key(scope), wrapped_key: wrapped}, key}
  end

  defp scratch_dir,
    do: Application.get_env(:tejente_knowledge, __MODULE__, [])[:scratch] || Scratch.default_dir()

  defp writer,
    do: Application.get_env(:tejente_knowledge, __MODULE__, [])[:write] || (&:file.write/2)

  defp disk_reason(:enospc), do: :no_space
  defp disk_reason(:edquot), do: :no_space
  defp disk_reason(other), do: other

  defp now_ms, do: System.monotonic_time(:millisecond)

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
