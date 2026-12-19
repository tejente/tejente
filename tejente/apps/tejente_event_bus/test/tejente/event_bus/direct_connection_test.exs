defmodule Tejente.EventBus.DirectConnectionTest do
  # `DATABASE_DIRECT_URL`: `LISTEN` and the migrations skip the pooled `DATABASE_URL`.
  use ExUnit.Case, async: false

  alias Tejente.EventBus.{DirectConnection, Release, TestRepo}
  alias Tejente.EventBus.Test.Outbox

  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(TestRepo, shared: true)

    on_exit(fn ->
      Application.delete_env(:tejente_event_bus, :direct_database_url)
      Ecto.Adapters.SQL.Sandbox.stop_owner(pid)
    end)

    :ok
  end

  defp direct!(database) do
    config = TestRepo.config()

    url =
      "ecto://#{config[:username]}:#{config[:password]}@#{config[:hostname]}:#{config[:port]}/#{database}"

    Application.put_env(:tejente_event_bus, :direct_database_url, url)
  end

  test "without a direct URL the repo's own configuration is used" do
    assert DirectConnection.config(TestRepo) == TestRepo.config()

    assert DirectConnection.with_repo_url(TestRepo, fn ->
             Application.fetch_env!(:tejente_event_bus, TestRepo)[:url]
           end) == nil
  end

  test "the direct URL takes the place of the pooled one" do
    before = Application.fetch_env!(:tejente_event_bus, TestRepo)

    Application.put_env(
      :tejente_event_bus,
      TestRepo,
      before ++ [url: "ecto://u:p@pooler:6432/pooled?ssl=true"]
    )

    on_exit(fn -> Application.put_env(:tejente_event_bus, TestRepo, before) end)

    Application.put_env(:tejente_event_bus, :direct_database_url, "ecto://du:dp@direct:5433/real")
    config = DirectConnection.config(TestRepo)

    assert {config[:hostname], config[:port], config[:database], config[:username]} ==
             {"direct", 5433, "real", "du"}

    refute config[:ssl]

    DirectConnection.with_repo_url(TestRepo, fn ->
      assert TestRepo.config()[:hostname] == "direct"
    end)

    assert TestRepo.config()[:hostname] == "pooler"
  end

  test "the outbox notifier LISTENs through the direct URL" do
    # another database of the same server stands for the direct connection
    direct!("postgres")
    start_supervised!({Tejente.EventBus.Notifier, Outbox})

    assert %{rows: [[count]]} =
             TestRepo.query!(
               "SELECT count(*) FROM pg_stat_activity WHERE datname = 'postgres' AND query = $1",
               [~s(LISTEN "event_bus_test_domain_events")]
             )

    assert count >= 1
  end

  test "a serving node migrates and rolls back through the direct URL" do
    database = "#{TestRepo.config()[:database]}_direct"
    options = Keyword.put(TestRepo.config(), :database, database)
    :ok = ensure_created(options)
    on_exit(fn -> Ecto.Adapters.Postgres.storage_down(options ++ [force_drop: true]) end)
    direct!(database)

    # nothing to revert: the migrator only creates its table, in the database it connects to
    assert :ok = Release.rollback(TestRepo, 99_999_999_999_999)

    {:ok, connection} = Postgrex.start_link(Keyword.delete(options, :pool))

    assert %{rows: [[table]]} =
             Postgrex.query!(
               connection,
               "SELECT to_regclass('event_bus_schema_migrations')::text",
               []
             )

    assert table == "event_bus_schema_migrations"
    GenServer.stop(connection)
  end

  defp ensure_created(options) do
    case Ecto.Adapters.Postgres.storage_up(options) do
      :ok -> :ok
      {:error, :already_up} -> :ok
    end
  end
end
