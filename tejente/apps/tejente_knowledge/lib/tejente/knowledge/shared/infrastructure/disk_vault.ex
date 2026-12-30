defmodule Tejente.Knowledge.Shared.Infrastructure.DiskVault do
  @moduledoc """
  Encrypted files on disk (AD1, ADR-026, ADR-031). Each file has its own key, wrapped with the key
  of its network, so `shred` can destroy one file's key. Content-addressed: the same bytes are
  stored once, and retention is never shortened. A network's files live in their own folder and
  are sealed with a key derived from the master key and the network id, so one network cannot
  read another's even by copying files. AES-256-GCM bound to the ref: a file swapped for another
  does not open. Losing the master key loses every file.

  A file that arrives as a stream (`put_stream/4`, a file sent in parts) is sealed in blocks, each
  authenticated with its place and whether it is the last (`BlockFile`, CU20, ADR-092); its record says
  `"format": "blocks-v1"`. A file whose record says nothing is the single block `put/3` has always written, and
  opens as it did. Parts wait encrypted under `<network>/.stage/<upload>/` until the file is completed.

  `purge/1` removes the whole folder of a network (TN10). It raises, removing nothing, on an id that is not the
  name of a folder, with no directory, or when the folder or its `.stage` is a symbolic link: it follows none,
  and what to do by hand is in "Files of a deleted network" of `docs/FILE_UPLOADS.md`.

  `config :tejente_knowledge, #{inspect(__MODULE__)}, dir: path, key: <<32 bytes>>`; optional
  `max_whole_bytes` (what `get/2` holds in memory of a file of blocks, 25,000,000) and `write` (a
  `fn io, data -> :ok | {:error, reason}`, what the files are written with: tests make the disk fill up).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Vault

  alias Tejente.Knowledge.Shared.Domain.VaultReadError
  alias Tejente.Knowledge.Shared.Infrastructure.{BlockFile, VaultSeal}
  alias Tejente.Shared.ReadGroup

  require Logger

  @ref ~r/^vault_[0-9a-f]{64}$/
  @upload ~r/^[A-Za-z0-9_-]{16,64}$/
  @stage ".stage"
  # a network id is a lowercase slug; `_` is that of the scope of the system check
  @folder ~r/\A[a-z0-9_][a-z0-9_-]*\z/
  @blocks "blocks-v1"
  @max_whole 25_000_000
  @salt 16

  @impl true
  def put(scope, content, meta) do
    ReadGroup.external!("the vault")

    hash = :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)
    ref = "vault_" <> hash

    written(scope, ref, fn ->
      over_kept(scope, ref, fn -> put_file(scope, ref, content, meta) end)
    end)
  end

  defp put_file(scope, ref, content, meta) do
    dir = network_dir(scope)
    File.mkdir_p!(dir)
    File.chmod!(dir, 0o700)

    # one writer of a ref at a time: two that store the same content must not mix their keys
    locked(dir, ref, fn ->
      previous = read_meta(dir, ref)

      file_key =
        if previous, do: unwrap(scope, previous, ref), else: :crypto.strong_rand_bytes(32)

      stored? = stored?(dir, ref)
      previous = if stored?, do: previous, else: without_format(previous)

      wrote? = !(previous && stored?)
      if wrote?, do: write(dir, ref <> ".bin", seal(content, file_key, ref))

      try do
        write_record(scope, dir, ref, meta, previous, file_key, nil)
      rescue
        error ->
          # a content whose key was not recorded cannot be opened: nothing of it stays
          if wrote?, do: File.rm(Path.join(dir, ref <> ".bin"))
          reraise error, __STACKTRACE__
      end

      {:ok, stored(ref)}
    end)
  end

  # A write the disk refuses (full, permissions, something in the way) is an error to answer, not a crash. The
  # log names the file, the path and the reason, never its content or a key.
  defp written(scope, ref, write) do
    write.()
  rescue
    error in File.Error ->
      refused(scope, ref, error.reason, error.path)

    error in File.RenameError ->
      refused(scope, ref, error.reason, "#{error.source} to #{error.destination}")
  end

  # What is already kept is read before writing over it. Not around the source of a stream: what it raises
  # when it cannot be read is for its caller, who knows where it came from.
  defp over_kept(scope, ref, write) do
    write.()
  rescue
    error in VaultReadError ->
      refused(scope, ref, error.reason, Path.join(network_dir(scope), ref <> ".json"))
  end

  defp refused(scope, ref, reason, path) do
    reason = reason(reason)

    Logger.error(
      "vault file #{ref} of network #{scope.network_id} could not be written: #{inspect(reason)} at #{path}"
    )

    {:error, reason}
  end

  @impl true
  def put_stream(scope, source, meta, fingerprint) do
    ReadGroup.external!("the vault")

    with {:ok, hash} <- hash_of(fingerprint) do
      ref = "vault_" <> hash
      written(scope, ref, fn -> put_blocks(scope, ref, hash, source, meta) end)
    end
  end

  defp put_blocks(scope, ref, hash, source, meta) do
    dir = network_dir(scope)
    File.mkdir_p!(dir)
    File.chmod!(dir, 0o700)

    file_key = :crypto.strong_rand_bytes(32)
    temp = Path.join(dir, stream_temporary_name(ref))

    case seal_stream(temp, file_key, ref, source) do
      {:ok, %{sha256: ^hash}} ->
        try do
          over_kept(scope, ref, fn -> commit_stream(scope, dir, ref, meta, temp, file_key) end)
        after
          # renamed into place or already removed, unless the commit failed before either
          File.rm(temp)
        end

      {:ok, _other} ->
        File.rm(temp)
        {:error, :hash_mismatch}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # The sealed temporary file becomes the file, unless another writer stored the same content first. If the
  # record cannot be written the content is removed too: a file with no record is unreadable and would be left.
  defp commit_stream(scope, dir, ref, meta, temp, file_key) do
    locked(dir, ref, fn ->
      previous = read_meta(dir, ref)

      if previous && stored?(dir, ref),
        do: commit_known(scope, dir, ref, meta, temp, previous),
        else: commit_new(scope, dir, ref, meta, without_format(previous), temp, file_key)
    end)
  end

  # A record whose content is gone (a removal of the local copy caught half way) gets it written back.
  defp stored?(dir, ref), do: File.regular?(Path.join(dir, ref <> ".bin"))

  # its retention stays; the form is that of what is written now
  defp without_format(nil), do: nil
  defp without_format(record), do: Map.delete(record, "format")

  defp commit_new(scope, dir, ref, meta, previous, temp, file_key) do
    bin = Path.join(dir, ref <> ".bin")

    try do
      File.chmod!(temp, 0o600)
      File.rename!(temp, bin)
      write_record(scope, dir, ref, meta, previous, file_key, @blocks)
      {:ok, stored(ref)}
    rescue
      error ->
        File.rm(bin)
        reraise error, __STACKTRACE__
    end
  end

  defp commit_known(scope, dir, ref, meta, temp, previous) do
    File.rm(temp)
    write_record(scope, dir, ref, meta, previous, unwrap(scope, previous, ref), nil)
    {:ok, stored(ref)}
  end

  defp stored(ref),
    do: %{ref: ref, fingerprint: "sha256:" <> String.replace_prefix(ref, "vault_", "")}

  defp hash_of("sha256:" <> hash) when byte_size(hash) == 64 do
    if hash =~ ~r/^[0-9a-f]{64}$/, do: {:ok, hash}, else: {:error, :invalid_fingerprint}
  end

  defp hash_of(_), do: {:error, :invalid_fingerprint}

  # What an enumerable of binaries becomes sealed in blocks at `path`; nothing is left at `path` if it fails.
  defp seal_stream(path, key, ref, source) do
    case BlockFile.create(path, key, VaultSeal.object_aad(ref), BlockFile.header(), writer()) do
      {:ok, file} -> pour(file, source)
      {:error, reason} -> {:error, reason(reason)}
    end
  end

  defp pour(file, source) do
    source
    |> Enum.reduce_while({:ok, file}, fn data, {:ok, file} ->
      case BlockFile.write(file, data) do
        {:ok, file} -> {:cont, {:ok, file}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, file} ->
        with {:error, reason} <- BlockFile.finish(file), do: {:error, reason(reason)}

      {:error, reason} ->
        BlockFile.abort(file)
        {:error, reason(reason)}
    end
  catch
    kind, error ->
      BlockFile.abort(file)
      :erlang.raise(kind, error, __STACKTRACE__)
  end

  defp write_record(scope, dir, ref, meta, previous, file_key, format) do
    record = %{
      "name" => meta.name,
      "media_type" => meta.media_type,
      "area" => meta.area,
      "visibility" => meta.visibility,
      "fingerprint" => "sha256:" <> String.replace_prefix(ref, "vault_", ""),
      "retain_until" => longest(previous && previous["retain_until"], meta[:retain_until]),
      "key" => Base.encode64(seal(file_key, network_key(scope), ref))
    }

    format = (previous && previous["format"]) || format
    record = if format, do: Map.put(record, "format", format), else: record
    write(dir, ref <> ".json", JSON.encode!(record))
  end

  defp locked(dir, ref, fun),
    do: :global.trans({{__MODULE__, Path.join(dir, ref)}, self()}, fun, [node()])

  defp reason(:enospc), do: :no_space
  defp reason(:edquot), do: :no_space
  defp reason(other), do: other

  defp writer, do: config()[:write] || (&:file.write/2)

  @impl true
  def get(scope, ref) do
    ReadGroup.external!("the vault")

    dir = network_dir(scope)

    with true <- ref_ok?(ref),
         %{} = meta <- read_meta(dir, ref),
         size when is_integer(size) <- content_size(dir, ref) do
      case meta["format"] do
        nil -> get_whole(scope, dir, meta, ref)
        @blocks -> blocks_whole(scope, dir, meta, ref, size)
      end
    else
      _ -> nil
    end
  end

  # one removed meanwhile is not there, as `get` says of what is not kept
  defp get_whole(scope, dir, meta, ref) do
    case File.read(Path.join(dir, ref <> ".bin")) do
      {:ok, sealed} -> opened(scope, meta, ref, sealed)
      {:error, :enoent} -> nil
      {:error, reason} -> VaultSeal.read_failed!(ref, reason)
    end
  end

  defp whole!(scope, dir, meta, ref) do
    case File.read(Path.join(dir, ref <> ".bin")) do
      {:ok, sealed} -> opened(scope, meta, ref, sealed)
      {:error, reason} -> VaultSeal.read_failed!(ref, reason)
    end
  end

  defp opened(scope, meta, ref, sealed),
    do: %{content: open(sealed, unwrap(scope, meta, ref), ref), meta: public(meta)}

  # The size of the content on disk, or nil when it is not there.
  defp content_size(dir, ref) do
    case File.stat(Path.join(dir, ref <> ".bin")) do
      {:ok, %{size: size}} -> size
      {:error, :enoent} -> nil
      {:error, reason} -> VaultSeal.read_failed!(ref, reason)
    end
  end

  # A file of blocks is read whole only up to what a caller that wants it whole may hold in memory.
  defp blocks_whole(scope, dir, meta, ref, size) do
    if BlockFile.plain_size(size, BlockFile.header_size()) <= max_whole(),
      do: %{content: scope |> block_stream(dir, meta, ref) |> Enum.join(), meta: public(meta)}
  end

  @impl true
  def open(scope, ref) do
    ReadGroup.external!("the vault")

    dir = network_dir(scope)

    with true <- ref_ok?(ref),
         %{} = meta <- read_meta(dir, ref),
         size when is_integer(size) <- content_size(dir, ref) do
      case meta["format"] do
        nil ->
          %{
            stream: Stream.map([:file], fn _ -> whole!(scope, dir, meta, ref).content end),
            size: max(size - 28, 0),
            meta: public(meta)
          }

        @blocks ->
          %{
            stream: block_stream(scope, dir, meta, ref),
            size: BlockFile.plain_size(size, BlockFile.header_size()),
            meta: public(meta)
          }
      end
    else
      _ -> nil
    end
  end

  @impl true
  def exists?(scope, ref) do
    dir = network_dir(scope)

    ref_ok?(ref) and File.regular?(Path.join(dir, ref <> ".json")) and
      File.regular?(Path.join(dir, ref <> ".bin"))
  end

  defp block_stream(scope, dir, meta, ref) do
    path = Path.join(dir, ref <> ".bin")
    header = BlockFile.header()
    key = unwrap(scope, meta, ref)

    case File.open(path, [:read, :binary], &IO.binread(&1, byte_size(header))) do
      {:ok, ^header} ->
        BlockFile.stream(path, key, VaultSeal.object_aad(ref), byte_size(header), ref)

      {:error, reason} ->
        VaultSeal.read_failed!(ref, reason)

      _ ->
        VaultSeal.cannot_open(ref)
    end
  end

  defp max_whole, do: config()[:max_whole_bytes] || @max_whole

  # The metadata holds the only copy of the file key: removing it first makes the content unreadable.
  @impl true
  def shred(scope, ref) do
    if ref_ok?(ref) do
      dir = network_dir(scope)
      File.rm(Path.join(dir, ref <> ".json"))
      File.rm(Path.join(dir, ref <> ".bin"))
    end

    :ok
  end

  @impl true
  def list_expired(scope, now) do
    dir = network_dir(scope)

    case File.ls(dir) do
      {:ok, names} ->
        for name <- Enum.sort(names),
            String.ends_with?(name, ".json"),
            ref = String.replace_suffix(name, ".json", ""),
            meta = readable_meta(dir, ref),
            expired?(meta["retain_until"], now),
            do: ref

      _ ->
        []
    end
  end

  @impl true
  def purge(scope) do
    File.rm_rf!(folder_to_purge!(scope))
    :ok
  end

  # What goes cannot be brought back: only the folder of this network, and only if all of it is there.
  defp folder_to_purge!(%{network_id: network} = scope) do
    if not (is_binary(network) and Regex.match?(@folder, network)) do
      raise ArgumentError,
            "vault: #{inspect(network)} is not a network folder name, nothing removed"
    end

    if config()[:dir] in [nil, ""],
      do: raise(ArgumentError, "vault: no directory, nothing removed")

    folder = network_dir(scope)

    for path <- [folder, Path.join(folder, @stage)],
        match?({:ok, %{type: :symlink}}, File.lstat(path)) do
      raise "vault: #{path} is a symbolic link, nothing removed. Before removing anything by hand " <>
              "read \"Files of a deleted network\" in docs/FILE_UPLOADS.md"
    end

    folder
  end

  # -- parts of a file that is being sent (CU19, CU23) ---------------------------------

  @impl true
  def stage_open(scope, upload, number) when is_integer(number) and number > 0 do
    if Regex.match?(@upload, upload),
      do: written(scope, "part #{number}", fn -> open_part(scope, upload, number) end),
      else: {:error, :invalid_upload}
  end

  defp open_part(scope, upload, number) do
    dir = stage_dir(scope, upload)
    File.mkdir_p!(dir)
    File.chmod!(Path.dirname(dir), 0o700)
    File.chmod!(dir, 0o700)

    salt = :crypto.strong_rand_bytes(@salt)
    temp = Path.join(dir, ".#{number}.#{Base.encode16(:crypto.strong_rand_bytes(6))}.tmp")
    key = stage_key(scope, upload, number, salt)
    header = BlockFile.header() <> salt

    case BlockFile.create(temp, key, stage_aad(upload, number), header, writer()) do
      {:ok, file} ->
        final = Path.join(dir, "#{number}.part")
        {:ok, %{file: file, final: final, dir: dir, scope: scope, number: number}}

      {:error, reason} ->
        {:error, reason(reason)}
    end
  end

  @impl true
  def stage_write(%{file: file} = handle, data) do
    case BlockFile.write(file, data) do
      {:ok, file} -> {:ok, %{handle | file: file}}
      {:error, reason} -> {:error, reason(reason)}
    end
  end

  @impl true
  def stage_close(%{file: file, final: final, dir: dir} = handle) do
    case BlockFile.finish(file) do
      {:ok, info} ->
        written(handle.scope, "part #{handle.number}", fn -> keep_part(file.path, final, info) end)

      {:error, reason} ->
        stage_abort(handle)
        _ = File.rmdir(dir)
        {:error, reason(reason)}
    end
  end

  defp keep_part(temp, final, info) do
    File.chmod!(temp, 0o600)
    File.rename!(temp, final)
    {:ok, info}
  rescue
    error ->
      File.rm(temp)
      reraise error, __STACKTRACE__
  end

  @impl true
  def stage_abort(%{file: file, dir: dir}) do
    BlockFile.abort(file)
    # an upload with no part left leaves no folder
    _ = File.rmdir(dir)
    :ok
  end

  @impl true
  def stage_parts(scope, upload) do
    dir = stage_dir(scope, upload)

    with true <- Regex.match?(@upload, upload),
         {:ok, names} <- File.ls(dir) do
      for name <- names,
          {number, ".part"} <- [Integer.parse(name)],
          {:ok, %{size: size}} <- [File.stat(Path.join(dir, name))],
          into: %{},
          do: {number, BlockFile.plain_size(size, BlockFile.header_size() + @salt)}
    else
      _ -> %{}
    end
  end

  @impl true
  def stage_stream(scope, upload, number) do
    path = Path.join(stage_dir(scope, upload), "#{number}.part")
    header = BlockFile.header()
    size = byte_size(header)

    label = "upload #{upload} part #{number}"

    with true <- Regex.match?(@upload, upload),
         {:ok, bytes} when is_binary(bytes) <-
           File.open(path, [:read, :binary], &IO.binread(&1, size + @salt)),
         true <- byte_size(bytes) == size + @salt,
         ^header <- binary_part(bytes, 0, size) do
      salt = binary_part(bytes, size, @salt)

      BlockFile.stream(
        path,
        stage_key(scope, upload, number, salt),
        stage_aad(upload, number),
        size + @salt,
        label
      )
    else
      {:error, reason} -> VaultSeal.read_failed!(label, reason)
      _ -> VaultSeal.cannot_open(label)
    end
  end

  @impl true
  def stage_drop(scope, upload) do
    if Regex.match?(@upload, upload), do: File.rm_rf!(stage_dir(scope, upload))
    :ok
  end

  @impl true
  def stage_sweep(scope, older_than) do
    root = Path.join(network_dir(scope), @stage)
    cutoff = DateTime.to_unix(older_than)

    case File.ls(root) do
      {:ok, names} ->
        for name <- Enum.sort(names), last_write(Path.join(root, name)) < cutoff do
          File.rm_rf(Path.join(root, name))
          name
        end

      _ ->
        []
    end
  end

  # The most recent change of a folder or of anything in it: a part being written counts. Whatever cannot be
  # read (an entry that vanished meanwhile, a file where a folder should be) does not count and does not stop
  # the sweep of the others; a folder with nothing readable is as old as it can be.
  defp last_write(dir) do
    names =
      case File.ls(dir) do
        {:ok, names} -> names
        _ -> []
      end

    [dir | Enum.map(names, &Path.join(dir, &1))]
    |> Enum.flat_map(fn path ->
      case File.stat(path, time: :posix) do
        {:ok, %{mtime: mtime}} -> [mtime]
        _ -> []
      end
    end)
    |> Enum.max(fn -> 0 end)
  end

  defp stage_dir(scope, upload), do: Path.join([network_dir(scope), @stage, to_string(upload)])

  defp stage_key(scope, upload, number, salt),
    do: VaultSeal.stage_key(network_key(scope), upload, number, salt)

  defp stage_aad(upload, number), do: VaultSeal.stage_aad(upload, number)

  # the parts on disk go with their folder and are swept; a retirement, which is inside a transaction that
  # may roll back, removes none
  @impl true
  def stage_bind(_scope, _upload, _document_id), do: :ok

  @impl true
  def stage_drop_document(_scope, _document_id), do: :ok

  # -- files -----------------------------------------------------------------------

  defp ref_ok?(ref), do: is_binary(ref) and Regex.match?(@ref, ref)

  # The record of a file, or nil when there is none; one that cannot be read or is not a record raises.
  defp read_meta(dir, ref) do
    with true <- ref_ok?(ref),
         {:ok, json} <- File.read(Path.join(dir, ref <> ".json")) do
      case JSON.decode(json) do
        {:ok, %{"key" => _} = record} -> record
        _ -> VaultSeal.cannot_open(ref)
      end
    else
      false -> nil
      {:error, :enoent} -> nil
      {:error, reason} -> VaultSeal.read_failed!(ref, reason)
    end
  end

  # as `read_meta/2`, for a listing that goes on past what it cannot read
  defp readable_meta(dir, ref) do
    read_meta(dir, ref)
  rescue
    VaultReadError -> nil
  end

  @doc false
  # The names of the files a write leaves when it dies half way: of a record or a content, and of a stream.
  # `DiskVault.Files` knows them by these.
  def temporary_name(name), do: ".#{name}.#{random_suffix()}"

  @doc false
  def stream_temporary_name(ref), do: temporary_name(ref) <> ".tmp"

  defp random_suffix, do: Base.encode16(:crypto.strong_rand_bytes(6))

  @doc false
  # Whether the record at `record_path` opens the content at `content_path` as that of `ref` (AD13): what was
  # set aside is put back only if it does.
  def opens?(scope, ref, record_path, content_path) do
    meta = record_path |> File.read!() |> JSON.decode!()
    key = unwrap(scope, meta, ref)

    digest =
      meta["format"]
      |> content_of(content_path, key, ref)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    ref == "vault_" <> Base.encode16(digest, case: :lower)
  rescue
    _ -> false
  end

  defp content_of(nil, path, key, ref), do: [open(File.read!(path), key, ref)]

  defp content_of(@blocks, path, key, ref),
    do: BlockFile.stream(path, key, VaultSeal.object_aad(ref), byte_size(BlockFile.header()), ref)

  defp write(dir, name, data) do
    temp = Path.join(dir, temporary_name(name))

    try do
      write!(temp, data)
      File.chmod!(temp, 0o600)
      File.rename!(temp, Path.join(dir, name))
    rescue
      error ->
        File.rm(temp)
        reraise error, __STACKTRACE__
    end
  end

  defp write!(path, data) do
    case File.open(path, [:write, :raw, :binary], &writer().(&1, data)) do
      {:ok, :ok} -> :ok
      {:ok, {:error, reason}} -> raise File.Error, reason: reason, action: "write to", path: path
      {:error, reason} -> raise File.Error, reason: reason, action: "open", path: path
    end
  end

  defp public(meta) do
    %{
      name: meta["name"],
      media_type: meta["media_type"],
      area: meta["area"],
      visibility: meta["visibility"],
      fingerprint: meta["fingerprint"],
      retain_until: meta["retain_until"] && elem(DateTime.from_iso8601(meta["retain_until"]), 1)
    }
  end

  defp longest(previous, nil), do: previous
  defp longest(nil, %DateTime{} = new), do: DateTime.to_iso8601(new)

  defp longest(previous, %DateTime{} = new) do
    {:ok, old, _} = DateTime.from_iso8601(previous)
    if DateTime.compare(new, old) == :gt, do: DateTime.to_iso8601(new), else: previous
  end

  defp expired?(nil, _now), do: false

  defp expired?(iso, now) do
    {:ok, at, _} = DateTime.from_iso8601(iso)
    DateTime.compare(at, now) != :gt
  end

  # -- keys and sealing ----------------------------------------------------------------

  defp config, do: Application.fetch_env!(:tejente_knowledge, __MODULE__)
  defp network_dir(scope), do: Path.join(config()[:dir], scope.network_id)

  defp network_key(scope), do: VaultSeal.network_key(config()[:key], scope.network_id)

  defp unwrap(scope, meta, ref) do
    case Base.decode64(to_string(meta["key"])) do
      {:ok, wrapped} -> open(wrapped, network_key(scope), ref)
      :error -> VaultSeal.cannot_open(ref)
    end
  end

  defp seal(plain, key, ref), do: VaultSeal.seal(plain, key, ref)
  defp open(sealed, key, ref), do: VaultSeal.open(sealed, key, ref)
end
