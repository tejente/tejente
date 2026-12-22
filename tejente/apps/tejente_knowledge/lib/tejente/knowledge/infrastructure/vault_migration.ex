defmodule Tejente.Knowledge.Infrastructure.VaultMigration do
  @moduledoc """
  Moving the files of a disk vault to S3 (AD10-AD13, ADR-106): `copy/2`, which may be run again and again, and
  `remove_local/2`, which destroys the local copy. Both are commands of the operator
  (`TejenteWeb.Release`), and only one of them runs at a time on a database.

  `networks` is what the `networks` context knows: id to status. A folder of a network that is deleted, or
  that it does not know, is neither copied nor removed; it is reported.

  **What counts as shredded.** The disk vault leaves nothing when it shreds, so a file that is not there
  proves nothing by itself (a directory that is not mounted looks the same). A content counts as shredded only
  when the records say so: nothing points at it any more (`CustodyEnd.custody_of/3`) and either a retired
  document had it or it was shredded on S3 (the mark of `vault_shredded`).
  """
  alias Tejente.Knowledge.Documents.Application.CustodyEnd
  alias Tejente.Knowledge.Infrastructure.Stores
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Shared.Domain.Scope

  alias Tejente.Knowledge.Shared.Infrastructure.{
    BlockFile,
    DiskVault,
    EctoNetworkStatus,
    EctoUnitOfWork,
    Repo,
    S3,
    S3Vault,
    Sql
  }

  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault.Files
  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault.{Parts, Records}

  @blocks "blocks-v1"
  # iv and tag of a file stored whole; the tag of a block
  @whole_overhead 28
  @tag 16
  @lock "vault_migration"
  # how long an upload is waited for before the job may remove its object, plus a second for each 50 kB
  @upload_seconds 3600

  @type status :: :active | :suspended | :deleted
  @type item :: %{network: String.t(), ref: String.t()}
  @type problem :: %{network: String.t(), ref: String.t() | nil, reason: String.t()}
  @type left :: %{network: String.t(), reason: :deleted | :unknown}

  @type copy_report :: %{
          copied: [item()],
          already: [item()],
          shredded: [item()],
          removed: [item()],
          missing: [item()],
          failed: [problem()],
          left: [left()],
          unfinished_parts: non_neg_integer()
        }

  @type removal_report :: %{
          deleted: [Path.t()],
          blocked: [problem()],
          failed: [problem()],
          left: [left()],
          unfinished_parts: non_neg_integer()
        }

  @type refusal :: :no_s3 | :busy | {:vault_dir, atom()}

  @doc """
  Copies to S3 every file of the disk vault that is not there, ciphertext and wrapped key as they are,
  records it once what the bucket holds opens with the sha256 of its ref, and removes from S3 what an earlier
  copy brought and has since been shredded on disk.

  `opts`: `dir:` (the directory of the vault, the configured one by default) and `on_step:`, a `fn step, file`
  called at `:uploaded` and `:verified` of each file.
  """
  @spec copy(%{String.t() => status()}, keyword()) :: {:ok, copy_report()} | {:error, refusal()}
  def copy(networks, opts \\ []) do
    report = %{
      copied: [],
      already: [],
      shredded: [],
      removed: [],
      missing: [],
      failed: [],
      left: [],
      unfinished_parts: 0
    }

    with_vault(opts, fn run ->
      report =
        run
        |> folders(networks)
        |> Enum.reduce(report, fn
          {:live, network}, report -> copy_network(run, network, report)
          {reason, network}, report -> leave(report, network, reason)
        end)

      :ok = remove_queued()
      {:ok, in_order(report)}
    end)
  end

  @doc """
  Removes the local copy: the files of the vault in the folders of the networks, each verified in S3 at that
  moment or shredded. When one is neither, nothing at all is deleted and `{:error, {:blocked, report}}` says
  which.

  `opts`: `confirm: true`, or `dry_run: true` to be told what would be deleted; `dir:`.
  """
  @spec remove_local(%{String.t() => status()}, keyword()) ::
          {:ok, removal_report()}
          | {:error, refusal() | :not_confirmed | {:blocked, removal_report()}}
  def remove_local(networks, opts \\ []) do
    dry_run? = opts[:dry_run] == true

    if dry_run? or opts[:confirm] == true,
      do: with_vault(opts, &remove(&1, networks, dry_run?)),
      else: {:error, :not_confirmed}
  end

  # -- what both need -------------------------------------------------------------------

  defp with_vault(opts, fun) do
    with {:ok, s3} <- s3(),
         {:ok, dir} <- vault_dir(opts) do
      on_step = opts[:on_step] || fn _, _ -> :ok end
      exclusively(fn -> listed(%{s3: s3, dir: dir, on_step: on_step}, fun) end)
    end
  end

  # listed under the lock: what is there now
  defp listed(run, fun) do
    case Files.root(run.dir) do
      {:ok, names} -> fun.(Map.put(run, :names, names))
      {:error, reason} -> {:error, {:vault_dir, reason}}
    end
  end

  defp s3 do
    case Application.get_env(:tejente_knowledge, S3Vault, [])[:s3] do
      nil -> {:error, :no_s3}
      config -> {:ok, config}
    end
  end

  defp vault_dir(opts) do
    case Keyword.get(opts, :dir, Application.get_env(:tejente_knowledge, DiskVault, [])[:dir]) do
      nil ->
        {:error, {:vault_dir, :not_set}}

      dir ->
        dir = Path.expand(dir)

        case Files.root(dir) do
          {:ok, _} -> {:ok, dir}
          {:error, reason} -> {:error, {:vault_dir, reason}}
        end
    end
  end

  # A lock of the session, on a connection kept for the whole run: no transaction is open meanwhile, and it is
  # released when the process dies with its connection.
  defp exclusively(fun) do
    Repo.checkout(
      fn ->
        if advisory("pg_try_advisory_lock") do
          try do
            fun.()
          after
            advisory("pg_advisory_unlock")
          end
        else
          {:error, :busy}
        end
      end,
      timeout: :infinity
    )
  end

  defp advisory(function) do
    %{rows: [[result]]} = Repo.query!("SELECT #{function}(hashtextextended($1, 0))", [@lock])
    result
  end

  # The networks to work on, and the folders to leave. A live network is looked at even without a folder.
  defp folders(run, networks) do
    (run.names ++ Map.keys(networks))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.flat_map(&folder_of(run, networks, &1))
  end

  defp folder_of(run, networks, name) do
    state = network_state(networks, name)

    if state == :live or Files.folder?(Path.join(run.dir, name)),
      do: [{state, name}],
      else: []
  end

  defp network_state(networks, name) do
    case Map.fetch(networks, name) do
      {:ok, :deleted} ->
        :deleted

      {:ok, _} ->
        if EctoNetworkStatus.status(Scope.new(name)) == :deleted, do: :deleted, else: :live

      :error ->
        :unknown
    end
  end

  defp deps(scope), do: struct!(%Deps{scope: scope, config: %{}}, Stores.postgres())

  # Whether the content is shredded, by what the records say (see the module).
  defp shredded?(scope, ref) do
    marked? = Records.marked?(scope, ref)

    if marked? or retired_mention?(scope, ref) do
      case CustodyEnd.custody_of(deps(scope), scope, ref) do
        :held -> false
        :retired -> true
        :unknown -> marked?
      end
    else
      false
    end
  end

  # spares decoding every document for a content no retired one names
  defp retired_mention?(%Scope{network_id: network}, ref) do
    ("SELECT 1 FROM knowledge.documents " <>
       "WHERE network_id = $1 AND status <> 'active' AND strpos(data::text, $2) > 0 LIMIT 1")
    |> Sql.rows([network, ref]) != []
  end

  defp held?(scope, ref), do: CustodyEnd.custody_of(deps(scope), scope, ref) == :held

  defp in_vault_lock(scope, fun),
    do: EctoUnitOfWork.in_areas(scope, [CustodyEnd.vault_lock()], fn _tx -> fun.() end)

  # -- the copy -------------------------------------------------------------------------

  defp copy_network(run, network, report) do
    scope = Scope.new(network)
    folder = Path.join(run.dir, network)

    case Files.network(folder) do
      {:ok, %{refs: refs, unfinished: unfinished}} ->
        report = %{report | unfinished_parts: report.unfinished_parts + unfinished}

        report =
          refs
          |> Enum.sort()
          |> Enum.reduce(report, fn {ref, entry}, report ->
            file = %{network: network, ref: ref, folder: folder, scope: scope, entry: entry}
            tally(report, file, copy_file(run, file))
          end)

        reconcile(folder, scope, refs, report)

      {:error, :enoent} ->
        case Records.from_disk(scope) do
          [] ->
            report

          refs ->
            reason =
              "its folder is not in the vault directory and #{length(refs)} file(s) were copied " <>
                "from it: nothing was removed from S3"

            push(report, :failed, problem(network, nil, reason))
        end

      {:error, reason} ->
        reason = "its folder cannot be read (#{reason}): nothing was copied or removed"
        push(report, :failed, problem(network, nil, reason))
    end
  end

  defp tally(report, _file, :nothing), do: report

  defp tally(report, file, {:failed, reason}),
    do: push(report, :failed, problem(file.network, file.ref, reason))

  defp tally(report, file, outcome),
    do: push(report, outcome, %{network: file.network, ref: file.ref})

  defp copy_file(_run, %{entry: %{json: :other}}),
    do: {:failed, "its record is not a regular file"}

  defp copy_file(_run, %{entry: %{bin: :other}}),
    do: {:failed, "its content is not a regular file"}

  # only a temporary file of it
  defp copy_file(_run, %{entry: %{json: nil, bin: nil}}), do: :nothing

  # a content whose key is gone: what a shred that stopped half way leaves
  defp copy_file(_run, %{entry: %{json: nil}} = file) do
    if Records.find(file.scope, file.ref) == nil and held?(file.scope, file.ref),
      do: {:failed, "it has no record with its key: it cannot be opened"},
      else: :nothing
  end

  defp copy_file(run, file) do
    cond do
      Records.find(file.scope, file.ref) -> refresh(file)
      shredded?(file.scope, file.ref) -> :shredded
      true -> send_file(run, file)
    end
  rescue
    # the message of an exception may carry what it was working with: only its name is told
    error -> {:failed, "failed (#{inspect(error.__struct__)})"}
  end

  defp refresh(file) do
    case read_record(file) do
      {:ok, record} ->
        :ok = Records.refresh(file.scope, file.ref, record.meta)
        :already

      failed ->
        unless_gone(file, failed)
    end
  end

  defp send_file(run, file) do
    path = Path.join(file.folder, file.ref <> ".bin")

    with {:ok, record} <- read_record(file),
         {:ok, size} <- plain_size(path, record.format) do
      object = %{
        object_key: S3Vault.new_object_key(file.scope),
        wrapped_key: record.wrapped_key,
        format: record.format,
        size: size
      }

      until = DateTime.add(DateTime.utc_now(), @upload_seconds + div(size, 50_000))
      :ok = Records.start_upload(file.scope, object.object_key, until)
      deliver(run, file, path, object, record.meta)
    else
      failed -> unless_gone(file, failed)
    end
  end

  # Sent, read back and only then recorded; whatever does not end recorded is queued for removal. What stops
  # the process leaves the announcement, which the job removes with its object once its time is past.
  defp deliver(run, file, path, object, meta) do
    step = %{network: file.network, ref: file.ref, object_key: object.object_key}

    result =
      with :ok <- S3.put_file(run.s3, object.object_key, path),
           :ok <- told(run, :uploaded, step),
           :ok <- S3Vault.verify(file.scope, file.ref, object),
           :ok <- told(run, :verified, step) do
        record(file, object, meta)
      end

    case result do
      :ok ->
        :copied

      :exists ->
        :already

      other ->
        _ = Records.abandon(file.scope, object.object_key, nil)
        not_recorded(file, other)
    end
  rescue
    error ->
      _ = Records.abandon(file.scope, object.object_key, nil)
      {:failed, "failed (#{inspect(error.__struct__)})"}
  end

  defp told(run, name, step) do
    run.on_step.(name, step)
    :ok
  end

  defp not_recorded(_file, :shredded), do: :shredded
  defp not_recorded(_file, :deleted), do: :nothing

  defp not_recorded(file, {:error, reason}),
    do: unless_gone(file, {:failed, explain(reason)})

  # Under the lock a retirement takes: what was shredded while the file was on its way is not recorded.
  defp record(file, object, meta) do
    in_vault_lock(file.scope, fn ->
      # not while the network is being deleted (the lock order of `Parts`)
      :ok = Parts.lock_network!(file.network, :shared)

      cond do
        EctoNetworkStatus.status(file.scope) == :deleted -> :deleted
        gone?(file) or shredded?(file.scope, file.ref) -> :shredded
        true -> Records.commit_copy(file.scope, file.ref, object, meta)
      end
    end)
  end

  # the disk vault removes the record first
  defp gone?(file), do: Files.state(Path.join(file.folder, file.ref <> ".json")) == nil

  # a file that a server shredded on disk while it was being copied is not a failure
  defp unless_gone(file, failed), do: if(gone?(file), do: :shredded, else: failed)

  defp read_record(file) do
    path = Path.join(file.folder, file.ref <> ".json")

    with {:ok, json} <- File.read(path),
         {:ok, %{"key" => key} = record} <- JSON.decode(json),
         format when format in [nil, @blocks] <- record["format"],
         {:ok, wrapped} <- Base.decode64(key),
         {:ok, retain_until} <- retention(record["retain_until"]) do
      meta = %{
        name: record["name"],
        media_type: record["media_type"],
        area: record["area"],
        visibility: record["visibility"],
        retain_until: retain_until
      }

      {:ok, %{wrapped_key: wrapped, format: format, meta: meta}}
    else
      _ -> {:failed, "its record cannot be read"}
    end
  end

  defp retention(nil), do: {:ok, nil}

  defp retention(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _} -> {:ok, at}
      _ -> :error
    end
  end

  # the size of the content of the file at `path`, from its own
  defp plain_size(path, format) do
    case File.lstat(path) do
      {:ok, %{type: :regular, size: size}} -> plain_size_of(size, format)
      _ -> {:failed, "its content file is missing"}
    end
  end

  defp plain_size_of(size, nil) when size >= @whole_overhead, do: {:ok, size - @whole_overhead}

  defp plain_size_of(size, @blocks) do
    header = BlockFile.header_size()

    if size >= header + @tag,
      do: {:ok, BlockFile.plain_size(size, header)},
      else: {:failed, "its content is truncated"}
  end

  defp plain_size_of(_size, _format), do: {:failed, "its content is truncated"}

  # AD12: what an earlier copy brought and the disk no longer has the key of
  defp reconcile(folder, scope, refs, report) do
    scope
    |> Records.from_disk()
    |> Enum.reject(&keyed?(refs, &1))
    |> Enum.reduce(report, &reconcile_ref(folder, scope, &1, &2))
  end

  defp reconcile_ref(folder, scope, ref, report) do
    case in_vault_lock(scope, fn -> reconciled(folder, scope, ref) end) do
      :kept -> report
      outcome -> push(report, outcome, %{network: scope.network_id, ref: ref})
    end
  end

  defp keyed?(refs, ref), do: match?(%{json: state} when state != nil, refs[ref])

  # Looked at again under the lock: the folder must still be there to be read and the record still not.
  defp reconciled(folder, scope, ref) do
    cond do
      not match?({:ok, _}, File.ls(folder)) -> :kept
      Files.state(Path.join(folder, ref <> ".json")) != nil -> :kept
      not shredded?(scope, ref) -> :missing
      Records.shred_from_disk(scope, ref) -> :removed
      true -> :kept
    end
  end

  # what was just queued goes now; what cannot, stays queued for the job of a server on S3
  defp remove_queued do
    S3Vault.remove_pending()
  rescue
    _ -> :ok
  end

  # -- the removal of the local copy ----------------------------------------------------

  defp remove(run, networks, dry_run?) do
    report = %{deleted: [], blocked: [], failed: [], left: [], unfinished_parts: 0}

    {report, plan} =
      run
      |> folders(networks)
      |> Enum.reduce({report, []}, fn
        {:live, network}, acc -> plan_network(run, network, acc)
        {reason, network}, {report, plan} -> {leave(report, network, reason), plan}
      end)

    plan = Enum.reverse(plan)

    cond do
      report.blocked != [] ->
        {:error, {:blocked, in_order(report)}}

      dry_run? ->
        {:ok, in_order(%{report | deleted: Enum.flat_map(plan, & &1.files)})}

      true ->
        {:ok, in_order(Enum.reduce(plan, report, &delete/2))}
    end
  end

  # What would be deleted in a folder, and what stops the whole removal.
  defp plan_network(run, network, {report, plan}) do
    scope = Scope.new(network)
    folder = Path.join(run.dir, network)

    case Files.network(folder) do
      {:ok, %{refs: refs, unfinished: unfinished}} ->
        report = %{report | unfinished_parts: report.unfinished_parts + unfinished}
        report = block_pending(report, scope, refs)
        target = %{scope: scope, folder: folder, files: [], refs: []}

        {report, target} =
          refs
          |> Enum.sort()
          |> Enum.reduce({report, target}, &plan_file/2)

        {report, [target | plan]}

      {:error, :enoent} ->
        {report, plan}

      {:error, reason} ->
        reason = "its folder cannot be read (#{reason})"
        {push(report, :blocked, problem(network, nil, reason)), plan}
    end
  end

  defp plan_file({ref, entry}, {report, target}) do
    case decide(target.scope, ref, entry) do
      :delete ->
        files = target.files ++ paths(target.folder, ref, entry)
        {report, %{target | files: files, refs: [ref | target.refs]}}

      :keep ->
        {report, target}

      {:block, reason} ->
        problem = problem(target.scope.network_id, ref, reason)
        {push(report, :blocked, problem), target}
    end
  end

  # What was shredded on disk and is still in S3 is removed by the copy, which must run first: once the local
  # copy is gone nothing tells a later run that it was the disk's.
  defp block_pending(report, scope, refs) do
    scope
    |> Records.from_disk()
    |> Enum.filter(&(not keyed?(refs, &1) and shredded?(scope, &1)))
    |> Enum.reduce(report, fn ref, report ->
      reason = "shredded on disk and still in S3: run the copy again first"
      push(report, :blocked, problem(scope.network_id, ref, reason))
    end)
  end

  defp decide(_scope, _ref, %{json: :other}), do: {:block, "its record is not a regular file"}
  defp decide(_scope, _ref, %{bin: :other}), do: {:block, "its content is not a regular file"}

  # temporary files alone: left when something still points at the content and it is not in S3
  defp decide(scope, ref, %{json: nil, bin: nil}) do
    if Records.find(scope, ref) == nil and held?(scope, ref), do: :keep, else: :delete
  end

  defp decide(scope, ref, entry) do
    case Records.find(scope, ref) do
      nil -> decide_unrecorded(scope, ref, entry)
      record -> verified(scope, ref, record)
    end
  rescue
    error -> {:block, "could not be checked (#{inspect(error.__struct__)})"}
  end

  defp verified(scope, ref, record) do
    case S3Vault.verify(scope, ref, record) do
      :ok -> :delete
      {:error, reason} -> {:block, "not verified in S3: " <> explain(reason)}
    end
  end

  # a content with no key is what a shred leaves, unless something still points at it
  defp decide_unrecorded(scope, ref, %{json: nil}) do
    if held?(scope, ref),
      do: {:block, "it has no record with its key and something points at it"},
      else: :delete
  end

  defp decide_unrecorded(scope, ref, _entry) do
    if shredded?(scope, ref), do: :delete, else: {:block, "it is not in S3"}
  end

  # the record, which holds the key, goes first
  defp paths(folder, ref, entry) do
    stored =
      for {kind, extension} <- [json: ".json", bin: ".bin"],
          entry[kind] == :file,
          do: Path.join(folder, ref <> extension)

    stored ++ Enum.sort(entry.temps)
  end

  defp delete(%{files: []}, report), do: report

  defp delete(target, report) do
    if Files.folder?(target.folder) do
      # before anything is deleted: S3 takes what the records say of retention, and from here on the disk says
      # nothing of what S3 keeps
      Enum.each(target.refs, &keep_retention(target, &1))
      :ok = Records.disown(target.scope, target.refs)
      Enum.reduce(target.files, report, &delete_file(target.scope.network_id, &1, &2))
    else
      reason = "its folder changed while it was being checked"
      push(report, :failed, problem(target.scope.network_id, nil, reason))
    end
  end

  defp keep_retention(target, ref) do
    case read_record(%{folder: target.folder, ref: ref}) do
      {:ok, record} -> Records.refresh(target.scope, ref, record.meta)
      {:failed, _} -> :ok
    end
  end

  defp delete_file(network, path, report) do
    with :file <- Files.state(path),
         :ok <- File.rm(path) do
      push(report, :deleted, path)
    else
      nil ->
        report

      _ ->
        push(report, :failed, problem(network, Path.basename(path), "could not be deleted"))
    end
  end

  # -- the report -----------------------------------------------------------------------

  defp leave(report, network, reason),
    do: push(report, :left, %{network: network, reason: reason})

  defp push(report, key, value), do: Map.update!(report, key, &[value | &1])

  defp in_order(report) do
    Map.new(report, fn
      {key, list} when is_list(list) -> {key, Enum.sort(list)}
      other -> other
    end)
  end

  defp problem(network, ref, reason), do: %{network: network, ref: ref, reason: reason}

  # only codes and names: never what a request carried
  defp explain({:s3, status, code}), do: "S3 answered #{status} #{code}"
  defp explain({:transport, reason}), do: "S3 could not be reached (#{inspect(reason)})"

  defp explain(:cannot_open),
    do: "what the bucket holds does not open with the content of its ref"

  defp explain(:upload_expired), do: "it took too long and was given up"
  defp explain(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp explain(_), do: "failed"
end
