defmodule Tejente.Knowledge.Postgres.QueryColumnsMigrationTest do
  # PF21: the migration that fills the rows written before the triggers, on a database of its own whose tables
  # belong to a role that row level security holds back, as the one that migrates in production may be, and with one
  # connection, as `bin/migrate`.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Tejente.Knowledge.Shared.Infrastructure.Repo

  @moduletag :postgres

  @before 20_270_123_100_000
  @migration 20_270_124_100_000
  @tables ~w(handoffs work_items work_claims)

  setup do
    # the migrator compiles the files again in the same run
    conflicts = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, conflicts) end)

    # dropping a database waits for a checkpoint, slow when other suites write
    config =
      Keyword.merge(Repo.config(),
        database: Repo.config()[:database] <> "_fill",
        timeout: 60_000
      )

    owner = "fill_owner_#{System.unique_integer([:positive])}_#{System.os_time(:millisecond)}"
    _ = Ecto.Adapters.Postgres.storage_down(config)
    :ok = Ecto.Adapters.Postgres.storage_up(config)

    admin = start(:admin, config, [])
    on_exit(fn -> clean(config, owner) end)
    previous = Repo.put_dynamic_repo(admin)
    on_exit(fn -> Repo.put_dynamic_repo(previous) end)

    migrate(admin, @before)
    hand_over(owner)

    %{
      config: config,
      admin: admin,
      owner: start(:owner, config, after_connect: {Postgrex, :query!, ["SET ROLE #{owner}", []]})
    }
  end

  defp start(id, config, opts) do
    options =
      config
      |> Keyword.merge(name: nil, pool: DBConnection.ConnectionPool, pool_size: 1)
      |> Keyword.merge(opts)

    start_supervised!(%{id: id, start: {Repo, :start_link, [options]}})
  end

  # the role is of the whole server: it goes once its database is gone
  defp clean(config, owner) do
    :ok = Ecto.Adapters.Postgres.storage_down(config)

    {:ok, conn} =
      config
      |> Keyword.take([:hostname, :port, :username, :password])
      |> Keyword.put(:database, "postgres")
      |> Postgrex.start_link()

    Postgrex.query!(conn, "DROP ROLE IF EXISTS #{owner}", [])
    GenServer.stop(conn)
  end

  defp hand_over(owner) do
    Repo.query!("CREATE ROLE #{owner} NOLOGIN NOSUPERUSER NOBYPASSRLS")

    for schema <- ~w(knowledge public) do
      Repo.query!("GRANT ALL ON SCHEMA #{schema} TO #{owner}")
      Repo.query!("GRANT ALL ON ALL TABLES IN SCHEMA #{schema} TO #{owner}")
    end

    for table <- @tables, do: Repo.query!("ALTER TABLE knowledge.#{table} OWNER TO #{owner}")
  end

  defp migrate(repo, version),
    do:
      Ecto.Migrator.run(Repo, Ecto.Migrator.migrations_path(Repo), :up,
        to: version,
        dynamic_repo: repo,
        migration_lock: false,
        log: false
      )

  # rows as the release before left them: an update that does not name `data` fires no trigger
  defp old_rows(network, count) do
    Repo.query!(
      """
      INSERT INTO knowledge.handoffs (network_id, id, data)
      SELECT $1, 'h' || n, '{"f": {"sender": "ana", "to": "luis", "expires_at": {"$dt": "2027-01-01T00:00:00Z"}}}'
        FROM generate_series(1, $2::int) n
      """,
      [network, count]
    )

    Repo.query!(
      """
      INSERT INTO knowledge.work_items (network_id, id, area, state, data)
      SELECT $1, 'w' || n, 'a', 'open', '{"f": {"links": [{"$am": {"id": "c1", "type": {"$a": "claim"}}}]}}'
        FROM generate_series(1, $2::int) n
      """,
      [network, count]
    )

    Repo.query!(
      "UPDATE knowledge.handoffs SET sender = NULL, recipient = NULL, expires_at = NULL"
    )

    Repo.query!("UPDATE knowledge.work_items SET claims_linked = NULL")
    Repo.query!("DELETE FROM knowledge.work_claims")
  end

  defp count(from), do: Repo.query!("SELECT count(*) FROM knowledge.#{from}").rows |> hd() |> hd()

  defp forced do
    %{rows: rows} =
      Repo.query!(
        "SELECT DISTINCT relforcerowsecurity FROM pg_class WHERE oid = ANY($1::text[]::regclass[])",
        [Enum.map(@tables, &("knowledge." <> &1))]
      )

    rows
  end

  test "PF21 the migration fills the old rows of every network, more than a batch, and forces row security again",
       %{owner: owner} do
    old_rows("n1", 1100)
    old_rows("n2", 3)
    assert count("handoffs WHERE sender IS NULL") == 1103

    assert migrate(owner, @migration) == [@migration]

    assert count(
             "handoffs WHERE sender = 'ana' AND recipient = 'luis' AND expires_at IS NOT NULL"
           ) == 1103

    assert count("work_items WHERE claims_linked") == 1103
    assert count("work_claims WHERE claim_id = 'c1'") == 1103
    assert forced() == [[true]]
  end

  test "PF21 a row that cannot be filled does not stop the migration nor the rows beside it", %{
    owner: owner
  } do
    old_rows("n1", 3)
    Repo.query!("ALTER TABLE knowledge.handoffs DISABLE TRIGGER handoffs_query_columns")

    Repo.query!(
      ~s|UPDATE knowledge.handoffs SET data = '{"f": {"expires_at": {"$dt": "2027-02-31T00:00:00Z"}}}' WHERE id = 'h2'|
    )

    Repo.query!("ALTER TABLE knowledge.handoffs ENABLE TRIGGER handoffs_query_columns")

    log = capture_log(fn -> assert migrate(owner, @migration) == [@migration] end)

    assert log =~ "knowledge.handoffs: 1 row(s)"
    assert count("handoffs WHERE expires_at IS NULL") == 1
    assert count("work_items WHERE claims_linked IS NULL") == 0
  end

  test "PF21 a long read of the table does not hold back the others behind the migration", %{
    config: config,
    owner: owner
  } do
    old_rows("n1", 3)
    reader = start(:reader, config, [])
    test = self()

    long_read =
      Task.async(fn ->
        Repo.put_dynamic_repo(reader)

        Repo.transaction(fn ->
          count("handoffs")
          send(test, :reading)
          receive do: (:stop -> :ok)
        end)
      end)

    assert_receive :reading, 5_000
    migration = Task.async(fn -> migrate(owner, @migration) end)

    # until the migration waits for the lock, and then until it lets the others go by
    wait_until(fn -> waiting() == 1 end)
    assert count("handoffs") == 3
    wait_until(fn -> waiting() == 0 end)

    send(long_read.pid, :stop)
    Task.await(long_read)
    assert Task.await(migration, 30_000) == [@migration]
    assert count("handoffs WHERE sender IS NULL") == 0
    assert forced() == [[true]]
  end

  defp waiting do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_locks WHERE NOT granted AND relation = 'knowledge.handoffs'::regclass"
      )

    count
  end

  defp wait_until(fun, tries \\ 500) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("it did not happen in time")
      true -> Process.sleep(10) && wait_until(fun, tries - 1)
    end
  end
end
