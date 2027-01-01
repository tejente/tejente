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
  alias Tejente.Knowledge.Imports.Application.{Check, Purge, Reindex, Write}
  alias Tejente.Knowledge.Imports.Domain.Fence
  alias Tejente.Knowledge.Infrastructure.Stores
  alias Tejente.Knowledge.Shared.Domain.{NetworkConfig, Scope}

  alias Tejente.Networks.Networks.Application.{
    Imports,
    ReadPackageRows,
    RequestImport,
    RunImport
  }

  alias Tejente.Networks.Networks.Domain.{NetworkId, NetworkImport}
  alias Tejente.Shared.Actor
  alias Tejente.Shared.NetworkPackage.Reader
  alias TejenteWeb.{Composition, InvitationLink, PlatformAccounts}

  require Logger

  @default_max_mb 5120
  # the rows of `networks` are written in one transaction, so there is a limit to them
  @max_network_rows 200_000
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

  @doc "Keeps part `number` (from 1) of the package. Every part but the last is `NetworkImport.part_size/0`."
  @spec put_part(Actor.t(), String.t(), pos_integer(), binary()) :: :ok | {:error, term()}
  def put_part(actor, id, number, data) when is_binary(data) do
    with {:ok, job} <- Imports.get(%{actor: actor, id: id}),
         :ok <- uploading(job),
         :ok <- part(job, number, byte_size(data)) do
      keep(job, number, data)
    end
  end

  @doc "The upload is complete: the import is queued. `email` is the administrator's."
  @spec submit(Actor.t(), String.t(), map()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def submit(actor, id, params) do
    with {:ok, job} <- Imports.get(%{actor: actor, id: id}),
         :ok <- uploading(job),
         :ok <- complete(job) do
      Imports.submit(%{
        actor: actor,
        id: id,
        email: params[:email],
        network_id: params[:network_id],
        platform?: platform?(params[:email])
      })
    end
  end

  @doc "One import with the numbers of the parts already received, for an upload that goes on."
  @spec status(Actor.t(), String.t()) ::
          {:ok, %{import: NetworkImport.t(), parts: [pos_integer()]}} | {:error, term()}
  def status(actor, id) do
    with {:ok, job} <- Imports.get(%{actor: actor, id: id}),
         do: {:ok, %{import: job, parts: received(job)}}
  end

  @spec list(Actor.t()) :: {:ok, [NetworkImport.t()]} | {:error, term()}
  def list(actor), do: Imports.run(%{actor: actor})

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

  defp received(%{state: :uploading} = job) do
    {vault, scope} = upload_store(job)
    vault.stage_parts(scope, job.id) |> Map.keys() |> Enum.sort()
  end

  defp received(_job), do: []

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
    scope = Scope.new("_upload_" <> job.id)
    {composed(scope.network_id).vault, scope}
  end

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
  Takes one import with work to do and does it, in the calling process. `:idle` when there is none. `step` is
  called after each step with its name (for tests).
  """
  @spec run_once(keyword()) :: :idle | :ok | :lost
  def run_once(opts \\ []) do
    holder = "#{node()}:#{Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)}"

    case RunImport.claim(Actor.system(), holder) do
      nil -> :idle
      job -> with_heartbeat(job, fn -> work(job, opts) end)
    end
  end

  # a long step does not let the lease end while the server that does it is alive
  defp with_heartbeat(job, fun) do
    {:ok, beat} = Task.start_link(fn -> beat(job) end)

    try do
      fun.()
    after
      Process.unlink(beat)
      Process.exit(beat, :kill)
    end
  end

  defp beat(job) do
    receive do
    after
      @heartbeat_ms ->
        case RunImport.update(job) do
          {:ok, _} -> beat(job)
          :lost -> :ok
        end
    end
  end

  defp work(%{state: :queued} = job, opts), do: import_package(job, opts)
  # the server that ran it died: what it wrote is purged and it is not tried again
  defp work(%{state: :running} = job, _opts), do: fail(job, "interrupted", nil)
  defp work(%{state: :activated} = job, opts), do: finish(job, opts)

  defp work(%{state: :uploading} = job, _opts) do
    drop_upload(job)
    done(job, %{state: :cancelled, upload_removed: true})
  end

  defp work(job, _opts) do
    drop_upload(job)
    done(job, %{upload_removed: true})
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
            take(job, package, dir, opts)
          after
            Reader.close(package)
          end
        end
      end)

    case result do
      {:ok, job, invitation, token} -> activated(job, invitation, token, opts)
      {:failed, job, reason, detail} -> fail(job, reason, detail)
      :lost -> :lost
    end
  rescue
    error ->
      # the kind only: a message may carry content of the network
      Logger.error(
        "network import #{job.id} failed: #{inspect(error.__struct__)}" <>
          Exception.format(:error, error, __STACKTRACE__)
      )

      fail(job, "error", inspect(error.__struct__))
  end

  defp open(job, dir) do
    path = Path.join(dir, "package.zip")
    {vault, scope} = upload_store(job)

    File.open!(path, [:write, :binary, :raw], fn io ->
      for number <- 1..NetworkImport.parts(job),
          chunk <- vault.stage_stream(scope, job.id, number) do
        :ok = :file.write(io, chunk)
        Workspace.touch(dir)
      end
    end)

    names = Stores.postgres().package_rows.collections() ++ ReadPackageRows.collections()

    with {:ok, package} <- Reader.open(path, collections: names),
         :ok <- verify(package) do
      {:ok, job, package}
    else
      {:error, refusal} -> {:failed, job, "invalid_package", inspect(refusal)}
    end
  end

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
         {:ok, job} <- reserve(job, d, network, hd(rows["networks.networks"])["name"]),
         :ok <- step(opts, "reserved"),
         :ok <- write(job, d, package, rows, dir, opts),
         :ok <- held(job, d) do
      activate(job, rows)
    else
      :lost -> :lost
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
    Enum.reduce_while(ReadPackageRows.collections(), {:ok, %{}, 0}, fn name, {:ok, all, count} ->
      read = Reader.reduce_collection(package, name, {[], count}, &collect/2)

      case read do
        {:ok, {_, count}} when count > @max_network_rows ->
          {:halt, {:error, "the package has too many rows of administration"}}

        {:ok, {lines, count}} ->
          {:cont, {:ok, Map.put(all, name, Enum.reverse(lines)), count}}

        {:error, refusal} ->
          {:halt, {:error, inspect(refusal)}}
      end
    end)
    |> case do
      {:ok, rows, _count} -> {:ok, rows}
      error -> error
    end
  end

  defp collect(line, {lines, count}) when count <= @max_network_rows,
    do: {[line | lines], count + 1}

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

  defp held(job, d), do: if(d.import_data.held?(d.scope, fence(job)), do: :ok, else: :lost)

  defp activate(job, rows) do
    case RunImport.activate(job, rows, platform?(job.email)) do
      {:ok, job, invitation, token} -> {:ok, job, invitation, token}
      {:error, :platform_account} -> {:failed, job, "account_not_eligible", nil}
      :lost -> :lost
    end
  end

  defp activated(job, invitation, token, opts) do
    open_network(job)
    step(opts, "activated")

    _ = InvitationLink.deliver_as_instance(invitation, token, name(job.network_id))
    finish(job, opts)
  end

  defp open_network(job) do
    d = composed(job.network_id)
    d.network_status.record(d.scope, :active)
  end

  defp name(network) do
    {:ok, _config, _status, name} = Composition.load_named(network)
    name
  end

  # the network works already: what is left is the upload and the indexes, which any server can go on with
  defp finish(job, opts) do
    open_network(job)
    drop_upload(job)
    d = Composition.scheduled_deps(job.network_id)

    renew = fn ->
      case RunImport.update(job, %{progress: "indexing"}) do
        {:ok, _} -> :ok
        :lost -> :lost
      end
    end

    step(opts, "indexing")

    case Reindex.run(d, renew) do
      :ok ->
        done(job, %{state: :done, progress: nil, upload_removed: true})

      {:error, :no_model} ->
        done(job, %{state: :done, progress: nil, upload_removed: true, detail: "no_model"})

      :lost ->
        :lost
    end
  end

  # only who holds the import purges it, and only what it reserved
  defp fail(job, reason, detail) do
    case RunImport.update(job) do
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
