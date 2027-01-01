defmodule TejenteWeb.NetworkImports do
  @moduledoc """
  The import of a whole network (SPRINT-181, ADR-158): what the instance administrator asks and what the server
  does. `networks` authorises every request; `knowledge` and `networks` are composed here. The package is sent in
  parts, kept sealed in the vault, and imported by one server at a time, which holds a lease. Nothing of the
  network can be used before it is activated, and what a failed import wrote is purged.

  The instance administrator sees the state of an import and never anything of what it brings.
  """
  alias Tejente.Accounts.Users.Application.FindUserIdByEmail
  alias Tejente.Knowledge.Exports.Application.Workspace
  alias Tejente.Knowledge.Imports.Application.{Check, Open, Purge, Reindex, Write}
  alias Tejente.Knowledge.Imports.Domain.Fence
  alias Tejente.Knowledge.Infrastructure.Stores
  alias Tejente.Knowledge.Shared.Domain.{NetworkConfig, PackagePassword, Scope}

  alias Tejente.Networks.Networks.Application.{
    Imports,
    ReadPackageRows,
    RequestImport,
    RunImport
  }

  alias Tejente.Networks.Networks.Domain.{NetworkId, NetworkImport}
  alias Tejente.Shared.Actor
  alias Tejente.Shared.NetworkPackage
  alias Tejente.Shared.NetworkPackage.{Formats, Reader}
  alias TejenteWeb.{Composition, InvitationLink, PlatformAccounts}

  require Logger

  @default_max_mb 5120
  # the rows of `networks` are written in one transaction, so there is a limit to them
  @max_network_rows 200_000
  # and to what they take in memory, as they are all held while the network is activated
  @max_network_bytes 128 * 1_048_576
  # times a server tries to build the indexes of an active network before it gives up
  @index_attempts 5
  @heartbeat_ms 30_000

  # -- what the instance administrator asks --------------------------------------

  @doc "The largest package this instance takes, in bytes."
  def max_bytes,
    do:
      Application.get_env(:tejente_web, __MODULE__, [])
      |> Keyword.get(:max_mb, @default_max_mb)
      |> Kernel.*(1024 * 1024)

  @doc "Starts an import, or answers the one of the same `request_id`."
  @spec start(Actor.t(), %{request_id: String.t(), size: pos_integer()}) ::
          {:ok, NetworkImport.t()} | {:error, term()}
  def start(actor, %{request_id: request_id, size: size}),
    do:
      RequestImport.run(%{
        actor: actor,
        request_id: request_id,
        size: size,
        max_size: max_bytes()
      })

  @doc "`:ok`, or why `email` cannot be the administrator of an import: asked before anything is uploaded."
  @spec check_administrator(Actor.t(), String.t() | nil) :: :ok | {:error, term()}
  def check_administrator(actor, email),
    do: Imports.check_administrator(%{actor: actor, email: email, platform?: platform?(email)})

  @doc "Keeps part `number` (from 1) of the package. Every part but the last is `NetworkImport.part_size/0`."
  @spec put_part(Actor.t(), String.t(), pos_integer(), binary()) :: :ok | {:error, term()}
  def put_part(actor, id, number, data) when is_binary(data) do
    with {:ok, job} <- Imports.get(%{actor: actor, id: id}),
         :ok <- uploading(job),
         :ok <- part(job, number, byte_size(data)),
         :ok <- keep(job, number, data) do
      received(actor, job)
    end
  end

  # a cancel, or the cleanup, may have crossed the part: what it left is removed
  defp received(actor, job) do
    case Imports.touch(%{actor: actor, id: job.id}) do
      {:ok, _} ->
        :ok

      {:error, {:invalid_transition, state}} = error ->
        if state in [:cancelled, :failed, :done], do: drop_upload(job)
        error

      error ->
        error
    end
  end

  @doc """
  Opens a protected file with its password, as soon as its first part is here (NI24, NI25): a wrong one is said
  at once and the parts stay for another try, until there are too many. What is kept is the derived key, sealed.
  """
  @spec unlock(Actor.t(), String.t(), term()) :: :ok | {:error, term()}
  def unlock(actor, id, password) do
    with {:ok, job} <- Imports.get(%{actor: actor, id: id}),
         :ok <- uploading(job),
         :ok <- begun_by(job, actor) do
      if NetworkImport.lock(job), do: :ok, else: try_password(actor, job, password)
    end
  end

  # the use cases ask it again with the row locked: this one says it before anything is read of the file
  defp begun_by(job, actor) do
    if NetworkImport.begun_by?(job, Actor.principal_id(actor)),
      do: :ok,
      else: {:error, :not_requester}
  end

  defp try_password(actor, job, password) do
    seal = seal(job)
    head = head(job)

    with {:ok, _} <- header(seal, head),
         {:ok, password} <- typed(password),
         {:ok, job} <- Imports.attempt(%{actor: actor, id: job.id}),
         {:ok, lock} <- seal.unlock(head, password, context(job)),
         {:ok, _} <- Imports.unlock(%{actor: actor, id: job.id, lock: lock}) do
      :ok
    else
      {:error, :wrong_password} -> wrong_password(actor, job.id)
      # the last try was counted and nobody ended the job: a server that died, or tries at once
      {:error, :too_many_passwords} -> too_many(actor, job.id)
      error -> error
    end
  end

  defp header(_seal, nil), do: {:error, :not_protected}

  defp header(seal, head) do
    case seal.header(head) do
      {:ok, header} -> {:ok, header}
      :plain -> {:error, :not_protected}
      {:error, reason} -> {:error, {:protection, reason}}
    end
  end

  # what is no password at all costs no try
  defp typed(password) do
    case PackagePassword.typed(password) do
      {:ok, ""} -> {:error, :no_password}
      {:ok, password} -> {:ok, password}
      {:error, _} -> {:error, :no_password}
    end
  end

  # read again: the try just made is counted in the row
  defp wrong_password(actor, id) do
    with {:ok, job} <- Imports.get(%{actor: actor, id: id}) do
      if NetworkImport.attempts(job) >= NetworkImport.max_attempts(),
        do: too_many(actor, id),
        else: {:error, :wrong_password}
    end
  end

  defp too_many(actor, id) do
    with {:ok, job} <- Imports.give_up(%{actor: actor, id: id}) do
      drop_upload(job)
      {:error, :too_many_passwords}
    end
  end

  # the first bytes of the file, once its first part is here
  defp head(job) do
    {vault, scope} = upload_store(job)
    wanted = seal(job).header_bytes()

    if Map.has_key?(vault.stage_parts(scope, job.id), 1),
      do: first_bytes(vault.stage_stream(scope, job.id, 1), wanted)
  end

  defp first_bytes(chunks, wanted) do
    Enum.reduce_while(chunks, <<>>, fn chunk, head ->
      head = head <> chunk

      if byte_size(head) < wanted,
        do: {:cont, head},
        else: {:halt, binary_part(head, 0, wanted)}
    end)
  end

  defp protected?(job) do
    head = head(job)
    head != nil and seal(job).protected?(head)
  end

  defp seal(job), do: composed(upload_scope(job).network_id).package_seal

  # what the sealed key of a password is bound to
  defp context(job), do: "import:" <> job.id

  # a protected file is handed over only by who began it, once it can be opened (the use case asks both again)
  defp opened(job, actor) do
    if protected?(job), do: unlocked(job, actor), else: {:ok, false}
  end

  defp unlocked(job, actor) do
    with :ok <- begun_by(job, actor),
         {:ok, _} <- header(seal(job), head(job)),
         do: if(NetworkImport.lock(job), do: {:ok, true}, else: {:error, :password_required})
  end

  @doc "The upload is complete: the import is queued. `email` is the administrator's."
  @spec submit(Actor.t(), String.t(), map()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def submit(actor, id, params) do
    with {:ok, job} <- Imports.get(%{actor: actor, id: id}),
         :ok <- uploading(job),
         :ok <- complete(job),
         {:ok, protected?} <- opened(job, actor) do
      Imports.submit(%{
        protected?: protected?,
        actor: actor,
        id: id,
        email: params[:email],
        network_id: params[:network_id],
        platform?: platform?(params[:email])
      })
    end
  end

  @doc """
  One import with the numbers of the parts already received, for an upload that goes on, and whether its file
  waits for its password (`locked`).
  """
  @spec status(Actor.t(), String.t()) ::
          {:ok, %{import: NetworkImport.t(), parts: [pos_integer()], locked: boolean()}}
          | {:error, term()}
  def status(actor, id) do
    with {:ok, job} <- Imports.get(%{actor: actor, id: id}) do
      locked = job.state == :uploading and is_nil(NetworkImport.lock(job)) and protected?(job)
      {:ok, %{import: %{job | protection: nil}, parts: kept(job), locked: locked}}
    end
  end

  @spec list(Actor.t()) :: {:ok, [NetworkImport.t()]} | {:error, term()}
  def list(actor) do
    with {:ok, jobs} <- Imports.run(%{actor: actor}),
         do: {:ok, Enum.map(jobs, &%{&1 | protection: nil})}
  end

  @spec cancel(Actor.t(), String.t()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def cancel(actor, id), do: Imports.cancel(%{actor: actor, id: id})

  @doc "A new link for the administrator of an imported network who has not joined; sent by mail."
  @spec invite_administrator(Actor.t(), String.t()) ::
          {:ok, InvitationLink.sent()} | {:error, term()}
  def invite_administrator(actor, id) do
    with {:ok, %{invitation: invitation, token: token}} <-
           RunImport.reissue(%{actor: actor, id: id}) do
      {:ok, InvitationLink.deliver_as_instance(invitation, token, name(invitation.network_id))}
    end
  end

  @doc """
  Builds again the indexes of an imported network for which they were given up, or left without meaning for
  lack of a model: the next round of a server does it.
  """
  @spec reindex(Actor.t(), String.t()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def reindex(actor, id), do: Imports.reindex(%{actor: actor, id: id})

  # -- the upload ------------------------------------------------------------------

  defp uploading(%{state: :uploading}), do: :ok
  defp uploading(%{state: state}), do: {:error, {:invalid_transition, state}}

  defp part(job, number, size) do
    if is_integer(number) and number >= 1 and number <= NetworkImport.parts(job) and
         size == NetworkImport.part_size(job, number),
       do: :ok,
       else: {:error, {:invalid, NetworkImport, :part}}
  end

  defp keep(job, number, data) do
    {vault, scope} = upload_store(job)

    with {:ok, handle} <- vault.stage_open(scope, job.id, number),
         do: write_part(vault, handle, data)
  end

  defp write_part(vault, handle, data) do
    case vault.stage_write(handle, data) do
      {:ok, handle} ->
        with {:ok, _} <- vault.stage_close(handle), do: :ok

      {:error, _} = error ->
        vault.stage_abort(handle)
        error
    end
  end

  defp kept(%{state: :uploading} = job) do
    {vault, scope} = upload_store(job)
    vault.stage_parts(scope, job.id) |> Map.keys() |> Enum.sort()
  end

  defp kept(_job), do: []

  defp complete(job) do
    {vault, scope} = upload_store(job)
    kept = vault.stage_parts(scope, job.id)

    if Enum.all?(1..NetworkImport.parts(job), fn n ->
         kept[n] == NetworkImport.part_size(job, n)
       end),
       do: :ok,
       else: {:error, :upload_incomplete}
  end

  # the parts are sealed with a key of their own, of no network: no id of a network starts with `_`
  defp upload_store(job) do
    scope = upload_scope(job)
    {composed(scope.network_id).vault, scope}
  end

  defp upload_scope(job), do: Scope.new("_upload_" <> job.id)

  defp drop_upload(job) do
    {vault, scope} = upload_store(job)
    :ok = vault.stage_drop(scope, job.id)
    :ok = vault.purge(scope)
  end

  # the deps of a network that may not exist yet: its adapters, with no configuration
  defp composed(network), do: Composition.deps(network, %NetworkConfig{})

  defp platform?(email) when is_binary(email) do
    case FindUserIdByEmail.run(%{actor: Actor.system(), email: email}) do
      {:ok, user_id} -> PlatformAccounts.platform?(user_id)
      _ -> false
    end
  end

  defp platform?(_email), do: false

  # -- the work of a server ---------------------------------------------------------

  @doc """
  Takes one import with work to do and does it, in the calling process. `:idle` when there is none. For tests:
  `step` is called after each step with its name, and `heartbeat_ms` and `renew` are those of the heartbeat.
  """
  @spec run_once(keyword()) :: :idle | :ok | :lost
  def run_once(opts \\ []) do
    holder = "#{node()}:#{Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)}"

    case RunImport.claim(Actor.system(), holder) do
      nil -> :idle
      job -> with_heartbeat(job, opts, fn -> work(job, opts) end)
    end
  end

  # a long step does not let the lease end while the server that does it is alive
  defp with_heartbeat(job, opts, fun) do
    every = Keyword.get(opts, :heartbeat_ms, @heartbeat_ms)
    renew = Keyword.get(opts, :renew, &RunImport.renew/1)
    {:ok, beat} = Task.start_link(fn -> beat(job, every, renew) end)

    try do
      fun.()
    after
      Process.unlink(beat)
      Process.exit(beat, :kill)
    end
  end

  defp beat(job, every, renew) do
    receive do
    after
      every -> if renewed(job, renew) != :lost, do: beat(job, every, renew)
    end
  end

  # A renewal that cannot be made now, because the database is away or because our own activation holds the row
  # of the job, is tried again at the next beat: it says nothing of who holds the import.
  defp renewed(job, renew) do
    renew.(job)
  rescue
    error -> not_renewed(job, inspect(error.__struct__))
  catch
    kind, _ -> not_renewed(job, to_string(kind))
  end

  defp not_renewed(job, why) do
    Logger.warning("network import #{job.id}: the lease was not renewed (#{why})")
    :not_renewed
  end

  defp work(%{state: :queued} = job, opts), do: import_package(job, opts)
  # the server that ran it died: what it wrote is purged and it is not tried again
  defp work(%{state: :running} = job, _opts), do: fail(job, "interrupted", nil)
  defp work(%{state: :activated} = job, opts), do: finish(job, opts)

  # abandoned: cancelled first, so that a submit that crosses this finds it so
  defp work(%{state: :uploading} = job, _opts) do
    case RunImport.update(job, %{state: :cancelled}) do
      {:ok, job} -> remove_upload(job)
      :lost -> :lost
    end
  end

  defp work(job, _opts), do: remove_upload(job)

  defp remove_upload(job) do
    drop_upload(job)
    done(job, %{upload_removed: true})
  end

  # what a server does with what is no longer its to import: a cancelled one loses its upload
  defp lost(job) do
    case RunImport.current(job) do
      {:ok, %{state: :cancelled} = job} -> remove_upload(job)
      _ -> :lost
    end
  end

  defp done(job, changes) do
    case RunImport.update(job, changes) do
      {:ok, _} -> :ok
      :lost -> :lost
    end
  end

  defp import_package(job, opts) do
    :ok = Workspace.sweep()

    result =
      Workspace.with_dir(fn dir ->
        with {:ok, job, package} <- open(job, dir) do
          try do
            :ok = step(opts, "opened")
            take(job, package, dir, opts)
          after
            Reader.close(package)
          end
        end
      end)

    case result do
      {:ok, job, invitation, token} -> activated(job, invitation, token, opts)
      {:failed, job, reason, detail} -> fail(job, reason, detail)
      :lost -> lost(job)
    end
  rescue
    error ->
      # the kind and where only: a message, or the arguments of a call, may carry content of the network
      Logger.error(
        "network import #{job.id} failed: #{inspect(error.__struct__)}\n" <>
          Exception.format_stacktrace(Enum.map(__STACKTRACE__, &without_arguments/1))
      )

      fail(job, "error", inspect(error.__struct__))
  end

  defp without_arguments({module, function, arguments, location}),
    do: {module, function, arity(arguments), Keyword.take(location, [:file, :line])}

  defp without_arguments({function, arguments, location}),
    do: {function, arity(arguments), Keyword.take(location, [:file, :line])}

  defp arity(arguments) when is_list(arguments), do: length(arguments)
  defp arity(arity), do: arity

  defp open(job, dir) do
    path = Path.join(dir, "package.zip")

    case assemble(job, dir, path) do
      :ok -> read_package(job, path)
      {:failed, reason} -> {:failed, job, reason, nil}
    end
  end

  # The parts as one file in the workspace; of a protected one, what it holds.
  defp assemble(job, dir, path) do
    {vault, scope} = upload_store(job)

    pieces =
      1..NetworkImport.parts(job)
      |> Stream.flat_map(&vault.stage_stream(scope, job.id, &1))
      |> Stream.each(fn _ -> Workspace.touch(dir) end)

    if protected?(job),
      do: unprotected(job, pieces, path),
      else: joined(pieces, path)
  end

  defp unprotected(job, pieces, path) do
    case seal(job).unprotect(NetworkImport.lock(job) || %{}, context(job), pieces, path) do
      :ok -> :ok
      {:error, :no_key} -> {:failed, "password_required"}
      {:error, :damaged} -> {:failed, "damaged_file"}
      {:error, {:unwritable, reason}} -> unwritable(reason, path)
      {:error, _} -> {:failed, "unsupported_protection"}
    end
  end

  defp joined(pieces, path) do
    File.open!(path, [:write, :binary, :raw], fn io ->
      Enum.reduce_while(pieces, :ok, fn piece, :ok -> written(io, piece, path) end)
    end)
  end

  defp written(io, piece, path) do
    case :file.write(io, piece) do
      :ok -> {:cont, :ok}
      {:error, reason} -> {:halt, unwritable(reason, path)}
    end
  end

  defp unwritable(reason, _path) when reason in [:enospc, :edquot], do: {:failed, "no_space"}

  defp unwritable(reason, path),
    do: raise(File.Error, reason: reason, action: "write the package", path: path)

  # Of an earlier format it is brought to the present one first (NP16); what comes out is checked as any other.
  defp read_package(job, path) do
    names = Stores.postgres().package_rows.collections() ++ ReadPackageRows.collections()
    converters = converters()

    with {:ok, package} <-
           Reader.open(path,
             collections: Formats.collections(names, converters),
             formats: Formats.oldest(converters)..NetworkPackage.format_version()
           ),
         :ok <- verify(package),
         {:ok, package} <- upgrade(package, Path.dirname(path), names, converters) do
      {:ok, job, package}
    else
      {:error, {format, _}} when format in [:newer_format, :older_format] ->
        {:failed, job, Atom.to_string(format), nil}

      {:error, refusal} ->
        {:failed, job, "invalid_package", NetworkPackage.describe_refusal(refusal)}
    end
  end

  defp upgrade(package, dir, names, converters) do
    case Formats.upgrade(package, dir, names, converters) do
      {:ok, ^package} -> {:ok, package}
      {:ok, written} -> with :ok <- verify(written), do: {:ok, written}
      error -> error
    end
  end

  # the tests give invented ones, of formats that never were
  defp converters,
    do:
      Keyword.get_lazy(
        Application.get_env(:tejente_web, __MODULE__, []),
        :converters,
        &Formats.converters/0
      )

  defp verify(package) do
    with {:error, _} = error <- Reader.verify(package) do
      Reader.close(package)
      error
    end
  end

  # everything is checked before anything is written
  defp take(job, package, dir, opts) do
    network = job.requested_network_id || package.manifest.network.id

    with {:ok, _} <- network_id(network),
         {:ok, rows} <- network_rows(package),
         :ok <- RunImport.check(package.manifest.network.id, rows),
         d = composed(network),
         :ok <- Check.run(d, package, actors(rows)),
         :ok <- step(opts, "checked"),
         {:ok, job} <- reserve(job, d, network, hd(rows["networks.networks"])["name"]),
         :ok <- step(opts, "reserved"),
         :ok <- write(job, d, package, rows, dir, opts) do
      activate(job, d, package, rows)
    else
      :lost -> :lost
      :deleted -> {:failed, job, "network_deleted", nil}
      :taken -> {:failed, job, "network_id_taken", nil}
      :invalid_network_id -> {:failed, job, "invalid_network_id", nil}
      {:error, detail} -> {:failed, job, "invalid_package", detail}
      {:reserved, job, reason} -> {:failed, job, reason, nil}
    end
  end

  defp network_id(id) do
    case NetworkId.new(id) do
      {:ok, _} = ok -> ok
      _ -> :invalid_network_id
    end
  end

  defp network_rows(package) do
    Enum.reduce_while(ReadPackageRows.collections(), {:ok, %{}, {0, 0}}, fn name,
                                                                            {:ok, all, size} ->
      case Reader.reduce_collection(package, name, {[], size}, &collect/2) do
        {:ok, {_, {count, bytes}}} when count > @max_network_rows or bytes > @max_network_bytes ->
          {:halt, {:error, "the package has too many rows of administration"}}

        {:ok, {lines, size}} ->
          {:cont, {:ok, Map.put(all, name, Enum.reverse(lines)), size}}

        {:error, refusal} ->
          {:halt, {:error, NetworkPackage.describe_refusal(refusal)}}
      end
    end)
    |> case do
      {:ok, rows, _size} -> {:ok, rows}
      error -> error
    end
  end

  # past a limit nothing more is kept
  defp collect(line, {lines, {count, bytes}})
       when count <= @max_network_rows and bytes <= @max_network_bytes,
       do: {[line | lines], {count + 1, bytes + :erlang.external_size(line)}}

  defp collect(_line, acc), do: acc

  defp members(rows), do: Map.get(rows, "networks.memberships", [])

  defp actors(rows) do
    reserved = Map.get(rows, "networks.reserved_actors", [])
    MapSet.new(members(rows) ++ reserved, & &1["actor_id"])
  end

  # the id, in both contexts: one that anything has is not taken
  defp reserve(job, d, network, name) do
    case RunImport.reserve(job, network, name) do
      {:ok, job} ->
        case d.import_data.reserve(d.scope, fence(job)) do
          :ok -> confirm(job, d)
          :taken -> {:reserved, job, "network_id_taken"}
        end

      other ->
        other
    end
  end

  # a server that lost its lease while it reserved takes its reservation back
  defp confirm(job, d) do
    case RunImport.update(job) do
      {:ok, job} ->
        {:ok, job}

      :lost ->
        _ = Purge.run(d, fence(job))
        :lost
    end
  end

  defp fence(job), do: %Fence{job: job.id, epoch: job.epoch}

  defp write(job, d, package, rows, dir, opts) do
    agents =
      for %{"kind" => "agent", "actor_id" => id} <- members(rows), into: MapSet.new(), do: id

    step = fn name ->
      case RunImport.update(job, %{progress: name}) do
        {:ok, _} -> step(opts, name)
        :lost -> :lost
      end
    end

    Write.run(d, package, fence(job), agents: agents, dir: dir, step: step)
  end

  defp step(opts, name) do
    Keyword.get(opts, :step, fn _ -> :ok end).(name)
    :ok
  end

  defp activate(job, d, package, rows) do
    platform? = platform?(job.email)
    activation = fn -> RunImport.activate(job, rows, platform?) end

    case Open.run(d, package, fence(job), activation) do
      {:ok, job, invitation, token} -> {:ok, job, invitation, token}
      {:error, :platform_account} -> {:failed, job, "account_not_eligible", nil}
      :deleted -> {:failed, job, "network_deleted", nil}
      :incomplete -> {:failed, job, "incomplete", nil}
      :lost -> :lost
    end
  end

  defp activated(job, invitation, token, opts) do
    step(opts, "activated")

    _ = InvitationLink.deliver_as_instance(invitation, token, name(job.network_id))
    finish(job, opts)
  end

  defp name(network) do
    {:ok, _config, _status, name} = Composition.load_named(network)
    name
  end

  # the network works already: what is left is the upload and the indexes, which any server can go on with.
  # Nothing here purges it, opens it again once it was, or goes on with one that was deleted.
  defp finish(job, opts) do
    d = Composition.scheduled_deps(job.network_id)
    :ok = d.import_data.opened(d.scope, job.id)
    drop_upload(job)

    if deleted?(d), do: gone(job), else: index(job, d, attempts(job), opts)
  end

  defp deleted?(d), do: d.network_status.status(d.scope) == :deleted

  defp gone(job),
    do:
      done(job, %{
        state: :failed,
        failure: "network_deleted",
        progress: nil,
        detail: nil,
        upload_removed: true
      })

  defp attempts(%{detail: "attempt " <> count}), do: String.to_integer(count)
  defp attempts(_job), do: 0

  defp indexed(job, detail),
    do: done(job, %{state: :done, progress: nil, upload_removed: true, detail: detail})

  # searches and `whoami` say it failed: it is not being done any more
  defp index(job, d, @index_attempts, _opts) do
    :ok = d.import_data.set_indexing(d.scope, "failed")
    indexed(job, "indexing_failed")
  end

  # counted before it is tried, so that an attempt that brings the server down counts too
  defp index(job, d, attempts, opts) do
    case RunImport.update(job, %{progress: "indexing", detail: "attempt #{attempts + 1}"}) do
      {:ok, job} -> reindex(job, d, opts)
      :lost -> :lost
    end
  end

  defp reindex(job, d, opts) do
    step(opts, "indexing")

    case Reindex.run(d, fn -> indexing(job, d) end) do
      :ok -> indexed(job, nil)
      {:error, :no_model} -> words_only(job, d)
      :deleted -> gone(job)
      :lost -> :lost
    end
  end

  defp words_only(job, d) do
    :ok = d.import_data.set_indexing(d.scope, nil)
    indexed(job, "no_model")
  end

  # between batches: still this server's, and the network still there
  defp indexing(job, d) do
    case RunImport.update(job) do
      {:ok, _} -> if deleted?(d), do: :deleted, else: :ok
      :lost -> :lost
    end
  end

  # only who holds the import purges it, and only what it reserved
  defp fail(job, reason, detail) do
    case RunImport.current(job) do
      {:ok, %{state: :cancelled} = job} ->
        remove_upload(job)

      {:ok, %{state: state} = job} when state in [:queued, :running] ->
        with :ok <- purge(job),
             {:ok, job} <- RunImport.release(job) do
          drop_upload(job)

          done(job, %{
            state: :failed,
            failure: reason,
            detail: detail && String.slice(detail, 0, 500),
            progress: nil,
            upload_removed: true
          })
        end

      # activated meanwhile: the next round finishes it
      {:ok, _} ->
        :ok

      :lost ->
        :lost
    end
  end

  # nothing to purge when this import never took the id in `knowledge`
  defp purge(%{network_id: nil}), do: :ok

  defp purge(job) do
    d = composed(job.network_id)
    _ = Purge.run(d, fence(job))
    :ok
  end
end
