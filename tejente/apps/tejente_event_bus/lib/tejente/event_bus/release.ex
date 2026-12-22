defmodule Tejente.EventBus.Release do
  @moduledoc """
  Runs the migrations of every bounded context inside a release (no Mix):

      bin/migrate                                    # rel/overlays/bin/migrate
      bin/<app> eval "Tejente.EventBus.Release.migrate()"
      bin/<app> eval "Tejente.EventBus.Release.rollback(<Ctx>.Shared.Infrastructure.Repo, 20260101000003)"

  The repos are the ones of the configured outboxes (`config :tejente_event_bus, outboxes`),
  one per context. Zero-downtime order: run `migrate/0` (expand migrations) before
  starting the new version; contract migrations ship in a later release.

  `migrate/0` opens one connection per repo (ADR-075). Ecto's migration lock needs a
  second one, so it is replaced by a session advisory lock on that single connection:
  it needs a session with Postgres, not a pooler in transaction mode. So `migrate/0` and
  `rollback/2` connect to `DATABASE_DIRECT_URL` when set (`Tejente.EventBus.DirectConnection`).
  """

  require Logger

  alias Tejente.EventBus.DirectConnection

  @lock_retry_ms 1_000

  @doc "Migrates every context repo up to the latest migration."
  def migrate do
    Enum.each(repos(), &migrate/1)
  end

  @doc "Rolls `repo` back to `version` (inclusive of later migrations only)."
  def rollback(repo, version) do
    load()

    if Process.whereis(repo),
      do: run_serving(repo, :down, to: version),
      else: run_offline(repo, &Ecto.Migrator.run(&1, :down, to: version))

    :ok
  end

  @doc """
  What `fun` answers with `repo` started, for an operator command: the repo of a node that serves, and else one
  of its own on a session with Postgres (`DATABASE_DIRECT_URL` when set), as a lock of the session needs.
  """
  def with_repo(repo, fun) do
    load()

    if Process.whereis(repo) do
      fun.()
    else
      DirectConnection.with_repo_url(repo, fn ->
        {:ok, result, _} = Ecto.Migrator.with_repo(repo, fn _ -> fun.() end, pool_size: 2)
        result
      end)
    end
  end

  @doc "Repos of the configured outboxes."
  def repos do
    load()

    for outbox <- Application.get_env(:tejente_event_bus, :outboxes, []) do
      config = outbox.config()
      Application.load(config.otp_app)
      config.repo
    end
  end

  # a node that serves already has its pool: there Ecto's own lock works
  defp migrate(repo) do
    if Process.whereis(repo),
      do: run_serving(repo, :up, all: true),
      else: run_offline(repo, &migrate_alone/1, pool_size: 1)
  end

  defp run_offline(repo, fun, opts \\ []) do
    DirectConnection.with_repo_url(repo, fn ->
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, fun, opts)
    end)
  end

  # the pool of a serving node may go through the pooler: with a direct URL, a pool apart
  defp run_serving(repo, direction, opts) do
    case DirectConnection.url() do
      nil ->
        Ecto.Migrator.run(repo, direction, opts)

      url ->
        {:ok, pid} = repo.start_link(name: nil, url: url, pool_size: 2)

        try do
          Ecto.Migrator.run(repo, direction, [dynamic_repo: pid] ++ opts)
        after
          Supervisor.stop(pid)
        end
    end
  end

  # The pool has one connection, so the session that takes the lock runs every migration,
  # and stopping the repo releases it.
  defp migrate_alone(repo) do
    lock(repo, :erlang.phash2({__MODULE__, repo}))
    Ecto.Migrator.run(repo, :up, all: true, migration_lock: false)
  end

  # asked again and again instead of waiting inside Postgres: a waiting statement would
  # deadlock a `CREATE INDEX CONCURRENTLY` of the node that holds the lock
  defp lock(repo, key) do
    case repo.query!("SELECT pg_try_advisory_lock($1)", [key], log: false) do
      %{rows: [[true]]} ->
        :ok

      _ ->
        Logger.info("#{inspect(repo)}: another node is migrating, waiting")
        Process.sleep(@lock_retry_ms)
        lock(repo, key)
    end
  end

  defp load do
    Application.ensure_all_started(:ssl)
    Application.load(:tejente_event_bus)
  end
end
