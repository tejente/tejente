defmodule Tejente.Networks.Postgres.OnboardingMigrationTest do
  # ON21: the migration that records the end of the onboarding, on a database of its own that has a network
  # from before it.
  use ExUnit.Case, async: false

  alias Tejente.Networks.Shared.Infrastructure.Repo

  @moduletag :postgres

  @before 20_261_226_100_001
  @migration 20_261_227_100_001

  setup do
    # the migrator compiles the files again in the same run
    conflicts = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, conflicts) end)

    # dropping a database waits for a checkpoint, slow when other suites write
    config =
      Keyword.merge(Repo.config(),
        database: Repo.config()[:database] <> "_migration",
        timeout: 60_000
      )

    _ = Ecto.Adapters.Postgres.storage_down(config)
    :ok = Ecto.Adapters.Postgres.storage_up(config)
    on_exit(fn -> :ok = Ecto.Adapters.Postgres.storage_down(config) end)

    {:ok, repo} =
      config
      |> Keyword.merge(name: nil, pool: DBConnection.ConnectionPool, pool_size: 2)
      |> Repo.start_link()

    previous = Repo.put_dynamic_repo(repo)
    on_exit(fn -> Repo.put_dynamic_repo(previous) end)
    %{repo: repo}
  end

  defp migrate(repo, direction, version),
    do:
      Ecto.Migrator.run(Repo, Ecto.Migrator.migrations_path(Repo), direction,
        to: version,
        dynamic_repo: repo,
        log: false
      )

  defp insert(id),
    do:
      Repo.query!(
        "INSERT INTO networks.networks (id, name, status, inserted_at, updated_at) VALUES ($1, $1, 'active', now(), now())",
        [id]
      )

  defp ended do
    %{rows: rows} =
      Repo.query!("SELECT id, onboarding_ended_at IS NOT NULL FROM networks.networks ORDER BY id")

    Map.new(rows, fn [id, ended?] -> {id, ended?} end)
  end

  test "ON21 it marks the networks that exist as ended, not the ones made later, and rolls back",
       %{repo: repo} do
    migrate(repo, :up, @before)
    insert("old")

    migrate(repo, :up, @migration)
    insert("new")
    assert ended() == %{"new" => false, "old" => true}

    migrate(repo, :down, @migration)

    assert %{rows: []} =
             Repo.query!(
               "SELECT 1 FROM information_schema.columns WHERE table_schema = 'networks' AND column_name = 'onboarding_ended_at'"
             )
  end
end
