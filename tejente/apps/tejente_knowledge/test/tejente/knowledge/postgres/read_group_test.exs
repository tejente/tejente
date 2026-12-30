defmodule Tejente.Knowledge.Postgres.ReadGroupTest do
  @moduledoc """
  PF38–PF40, ADR-149: the reads of one operation share a read only transaction of one network, and nothing
  outside the server is called while it holds its connection. Real connections, as a node of the product has
  them, and two networks of the test's own.
  """
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  alias Tejente.Knowledge.Shared.Infrastructure.{
    DiskVault,
    EctoReadGroup,
    EctoUnitOfWork,
    HashingEmbedder,
    OpenRouter,
    Repo,
    Sql
  }

  alias Tejente.Knowledge.Test.{Postgres, QueryCount}

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    suffix = System.unique_integer([:positive])
    [a, b] = networks = ["reads-a-#{suffix}", "reads-b-#{suffix}"]
    Enum.each(networks, &add/1)

    on_exit(fn ->
      for table <- ~w(network_status events), network <- networks do
        Repo.query!("DELETE FROM knowledge.#{table} WHERE network_id = $1", [network])
      end
    end)

    %{a: a, b: b}
  end

  defp add(network) do
    Sql.run(
      "INSERT INTO knowledge.network_status (network_id, status, updated_at) VALUES ($1, 'active', now())",
      [network]
    )
  end

  # every network whose status the session can read, asked as a query that forgot its filter would
  defp seen(network) do
    "SELECT network_id FROM knowledge.network_status WHERE network_id LIKE 'reads-%' OR network_id = $1"
    |> Sql.rows([network])
    |> List.flatten()
    |> Enum.sort()
  end

  # what the session that answers has set, and the role it runs as
  defp session(network) do
    [[role, setting, read_only, _]] =
      Sql.rows(
        "SELECT current_user::text, current_setting('app.network_id', true), current_setting('transaction_read_only'), $1::text",
        [network]
      )

    {role, setting, read_only}
  end

  # what a connection of the pool has set between two operations
  defp bare do
    %{rows: [[role, setting, read_only]]} =
      Repo.query!(
        "SELECT current_user::text, current_setting('app.network_id', true), current_setting('transaction_read_only')"
      )

    {role, setting, read_only}
  end

  test "PF38 five reads of a group send begin, setting, reset and commit once", %{a: a} do
    {_, statements} =
      QueryCount.count(fn -> Sql.read_only(a, fn -> for _ <- 1..5, do: seen(a) end) end)

    sql = Enum.map(statements, & &1.sql)

    assert length(sql) == 9
    assert Enum.count(sql, &(&1 == "begin")) == 1
    assert Enum.count(sql, &(&1 == "commit")) == 1
    assert Enum.count(sql, &(&1 =~ "set_config('app.network_id', $1")) == 1
    assert Enum.count(sql, &(&1 =~ "set_config('role', 'none'")) == 1
    assert QueryCount.numbers(statements) == {5, 9}
  end

  test "PF38 a group answers what its work answers, through its port", %{a: a} do
    assert EctoReadGroup.run(Scope.new(a), fn -> seen(a) end) == [a]
  end

  test "PF39 a group runs as the app role, of its network, read only", %{a: a, b: b} do
    Sql.read_only(a, fn ->
      assert session(a) == {"tejente_app", a, "on"}
      assert seen(a) == [a]
      refute b in seen(a)
    end)
  end

  test "PF39 nothing of a group stays in the connection", %{a: a} do
    {owner, "", "off"} = bare()
    Sql.read_only(a, fn -> seen(a) end)

    assert {^owner, "", "off"} = bare()
  end

  test "PF39 a group inside one of its network joins it", %{a: a} do
    {_, statements} =
      QueryCount.count(fn ->
        Sql.read_only(a, fn ->
          Sql.read_only(a, fn -> seen(a) end)
          assert session(a) == {"tejente_app", a, "on"}
        end)
      end)

    assert Enum.count(statements, &(&1.sql == "begin")) == 1
  end

  test "PF39 another network inside a group is refused, its reads and its group", %{a: a, b: b} do
    for attempt <- [fn -> seen(b) end, fn -> Sql.read_only(b, fn -> seen(b) end) end] do
      Sql.read_only(a, fn ->
        assert_raise ArgumentError, ~r/inside the reads of/, attempt
        assert seen(a) == [a]
      end)
    end

    assert Sql.read_only(b, fn -> seen(b) end) == [b]
  end

  test "PF39 a group inside a unit of work joins it and leaves it writing", %{a: a, b: b} do
    EctoUnitOfWork.in_area(Scope.new(a), "area", fn %Tx{} ->
      Sql.read_only(a, fn -> assert session(a) == {"tejente_app", a, "off"} end)
      assert_raise ArgumentError, ~r/inside the unit of work/, fn -> Sql.read_only(b, &bare/0) end

      assert Sql.run(
               "UPDATE knowledge.network_status SET updated_at = now() WHERE network_id = $1",
               [a]
             ) == 1
    end)
  end

  test "PF39 a group inside another transaction makes nothing read only", %{a: a} do
    {:ok, 1} =
      Repo.transaction(fn ->
        Sql.read_only(a, fn -> seen(a) end)

        Sql.run("UPDATE knowledge.network_status SET updated_at = now() WHERE network_id = $1", [
          a
        ])
      end)
  end

  test "PF38 PostgreSQL refuses a write inside a group", %{a: a} do
    assert_raise Postgrex.Error, ~r/read-only transaction/, fn ->
      Sql.read_only(a, fn ->
        Sql.run("DELETE FROM knowledge.network_status WHERE network_id = $1", [a])
      end)
    end

    assert seen(a) == [a]
  end

  test "PF38 a unit of work or a query across networks is refused inside a group", %{a: a} do
    Sql.read_only(a, fn ->
      assert_raise ArgumentError, ~r/a unit of work inside a group of reads/, fn ->
        Sql.unit_of_work(a, fn -> :ok end)
      end

      assert_raise ArgumentError, ~r/inside a group of reads/, fn ->
        Sql.instance_rows("SELECT 1", [])
      end

      assert_raise ArgumentError, ~r/inside a group of reads/, fn ->
        Sql.instance_run("SELECT 1", [])
      end

      # none of them touched what the group had set
      assert session(a) == {"tejente_app", a, "on"}
    end)

    assert_raise ArgumentError, ~r/a unit of work inside a group of reads/, fn ->
      Sql.read_only(a, fn -> EctoUnitOfWork.in_area(Scope.new(a), "area", fn _ -> :ok end) end)
    end
  end

  test "PF39 after a read that fails the next one is of its own network", %{a: a, b: b} do
    assert_raise Postgrex.Error, fn ->
      Sql.read_only(a, fn ->
        Sql.rows("SELECT 1/0 FROM knowledge.network_status WHERE network_id = $1", [a])
      end)
    end

    refute Tejente.Shared.ReadGroup.open?()
    assert seen(b) == [b]
    assert Sql.read_only(b, fn -> seen(b) end) == [b]
    assert {_, "", "off"} = bare()
  end

  test "PF39 the one connection of a pool is clean for the next network, also after a failure",
       %{a: a, b: b} do
    {:ok, pool} = Repo.start_link(name: nil, pool: DBConnection.ConnectionPool, pool_size: 1)
    before = Repo.put_dynamic_repo(pool)
    on_exit(fn -> Process.exit(pool, :normal) end)

    pid = fn -> hd(hd(Repo.query!("SELECT pg_backend_pid()").rows)) end
    first = pid.()

    assert Sql.read_only(a, fn -> seen(a) end) == [a]
    assert {_, "", "off"} = bare()

    assert_raise RuntimeError, "stop", fn ->
      Sql.read_only(a, fn ->
        seen(a)
        raise "stop"
      end)
    end

    assert {_, "", "off"} = bare()
    assert Sql.read_only(b, fn -> {seen(b), session(b)} end) == {[b], {"tejente_app", b, "on"}}
    assert seen(a) == [a]
    assert pid.() == first

    Repo.put_dynamic_repo(before)
  end

  test "PF39 a process started inside a group does not share it", %{a: a} do
    Sql.read_only(a, fn ->
      task =
        Task.async(fn ->
          {Tejente.Shared.ReadGroup.open?(), session(a),
           hd(hd(Repo.query!("SELECT pg_backend_pid()").rows))}
        end)

      {open?, session, backend} = Task.await(task)

      refute open?
      assert session == {"tejente_app", a, "off"}
      refute backend == hd(hd(Repo.query!("SELECT pg_backend_pid()").rows))
    end)
  end

  describe "a call outside the server inside a group" do
    test "PF40 to the model fails and names it", %{a: a} do
      assert_raise RuntimeError, ~r/OpenRouter \(the model.*inside a group of reads/, fn ->
        Sql.read_only(a, fn ->
          OpenRouter.post(Scope.new(a), "/chat/completions", %{}, 1_000)
        end)
      end
    end

    test "PF40 to the embedder fails and names it", %{a: a} do
      assert_raise RuntimeError, ~r/the embedder inside a group of reads/, fn ->
        Sql.read_only(a, fn -> HashingEmbedder.embed(Scope.new(a), ["text"], :query) end)
      end
    end

    test "PF40 to the vault fails and names it", %{a: a} do
      assert_raise RuntimeError, ~r/the vault inside a group of reads/, fn ->
        Sql.read_only(a, fn -> DiskVault.get(Scope.new(a), "vault_none") end)
      end
    end

    test "PF40 outside the tests it is only written to the log", %{a: a} do
      Application.put_env(:tejente_shared, :external_in_read_group, :log)
      on_exit(fn -> Application.put_env(:tejente_shared, :external_in_read_group, :raise) end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:ok, [_]} =
                   Sql.read_only(a, fn ->
                     HashingEmbedder.embed(Scope.new(a), ["text"], :query)
                   end)
        end)

      assert log =~ "a call to the embedder inside a group of reads"
    end
  end
end
