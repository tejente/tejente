defmodule Mix.Tasks.Ddd.CheckMigrations do
  @shortdoc "Checks migrations, schemas and event payloads for version compatibility"
  @moduledoc """
      MIX_ENV=test mix ddd.check_migrations [--lock] [--only lint,lock,shape,drift,events]

  Run from the umbrella root against the (test) database. For every context of
  `config :tejente_event_bus, outboxes` it migrates the repo and runs the checks of
  `Tejente.EventBus.MigrationCheck`: dangerous operations, immutability of applied
  migrations (`priv/repo/migrations.lock`), schema prefix/outbox shape, Ecto schema
  vs database drift and decodability of frozen event payloads.

  `--lock` records new migrations in the lock files after you reviewed them.
  Exits with status 1 when any issue is found.
  """
  use Mix.Task
  use Boundary, top_level?: true, deps: [Tejente.EventBus]

  alias Tejente.EventBus.MigrationCheck

  @checks ~w(lint lock shape drift events)

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [lock: :boolean, only: :string])
    only = if opts[:only], do: String.split(opts[:only], ","), else: @checks

    Mix.Task.run("app.config")
    contexts = MigrationCheck.contexts()
    if contexts == [], do: Mix.shell().info("no outboxes configured: nothing to check")

    if "drift" in only, do: start_and_migrate(contexts)

    issues =
      Enum.flat_map(only, fn
        "lint" -> MigrationCheck.lint(Enum.flat_map(contexts, &MigrationCheck.migrations/1))
        "lock" -> Enum.flat_map(contexts, &MigrationCheck.lock(&1, write: opts[:lock]))
        "shape" -> Enum.flat_map(contexts, &MigrationCheck.shape/1)
        "drift" -> Enum.flat_map(contexts, &MigrationCheck.drift/1)
        "events" -> events()
        other -> Mix.raise("unknown check #{other} (#{Enum.join(@checks, ", ")})")
      end)

    report(issues, only)
  end

  defp start_and_migrate(contexts) do
    {:ok, _} = Application.ensure_all_started(:ecto_sql)
    {:ok, _} = Application.ensure_all_started(:postgrex)

    for %{repo: repo} <- contexts do
      # plain pool: the test config uses the SQL sandbox pool
      case repo.start_link(pool: DBConnection.ConnectionPool, pool_size: 2, log: false) do
        {:ok, _} -> :ok
        {:error, {:already_started, _}} -> :ok
      end

      Ecto.Migrator.run(repo, :up, all: true, log: false)
    end
  end

  defp events do
    for app <- umbrella_apps(),
        String.ends_with?(to_string(app), "_contracts"),
        do: Application.load(app)

    MigrationCheck.events()
  end

  defp umbrella_apps do
    if Mix.Project.umbrella?(), do: Map.keys(Mix.Project.apps_paths()), else: []
  end

  defp report([], only) do
    Mix.shell().info("ddd.check_migrations: #{Enum.join(only, ", ")} — no issues")
  end

  defp report(issues, _only) do
    for {check, group} <- Enum.group_by(issues, & &1.check) do
      Mix.shell().error("[#{check}]")
      Enum.each(group, &print_issue/1)
    end

    Mix.raise("ddd.check_migrations: #{length(issues)} issue(s)")
  end

  defp print_issue(%{path: path, line: line, message: message}) do
    where = [path && Path.relative_to_cwd(path), line] |> Enum.reject(&is_nil/1) |> Enum.join(":")
    Mix.shell().error("  #{if where != "", do: where <> " — ", else: ""}#{message}")
  end
end
