defmodule Tejente.Accounts.Postgres.OAuthRevokeMigrationTest do
  # OA10: the migration that lets the clients registered before it revoke their tokens, on a database of its
  # own that has some from before it.
  use ExUnit.Case, async: false

  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @moduletag :postgres

  @before 20_261_225_110_000
  @migration 20_261_226_130_000

  setup do
    # the migrator compiles the files again in the same run
    conflicts = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, conflicts) end)

    config =
      Keyword.merge(Repo.config(), database: Repo.config()[:database] <> "_accounts_migration")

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

  defp migrate(repo, direction, opts),
    do:
      Ecto.Migrator.run(
        Repo,
        Ecto.Migrator.migrations_path(Repo),
        direction,
        Keyword.merge(opts, dynamic_repo: repo, log: false)
      )

  defp insert(name, grants, public_revoke),
    do:
      Repo.query!(
        """
        INSERT INTO oauth_clients
          (id, name, secret, supported_grant_types, public_revoke, authorization_code_ttl, access_token_ttl, private_key, inserted_at, updated_at)
        VALUES (gen_random_uuid(), $1, 'invented', $2::text[]::varchar(255)[], $3, 60, 3600, 'invented', now(), now())
        """,
        [name, grants, public_revoke]
      )

  defp grants do
    %{rows: rows} = Repo.query!("SELECT name, supported_grant_types FROM oauth_clients")
    Map.new(rows, fn [name, grants] -> {name, grants} end)
  end

  test "OA10 it gives revoke, once, to the clients that revoke without a secret and lack it",
       %{repo: repo} do
    two = ["authorization_code", "refresh_token"]
    migrate(repo, :up, to: @before)
    insert("old", two, true)
    insert("had", ["revoke" | two], true)
    insert("private", two, false)

    after_it = %{"old" => two ++ ["revoke"], "had" => ["revoke" | two], "private" => two}

    migrate(repo, :up, to: @migration)
    assert grants() == after_it

    # its down does nothing, so going down and up runs it a second time over the same rows
    migrate(repo, :down, to: @migration)
    assert grants() == after_it
    migrate(repo, :up, to: @migration)
    assert grants() == after_it
  end
end
