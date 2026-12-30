defmodule Tejente.Knowledge.Postgres.LexicalWordsMigrationTest do
  # PF44: the migration that writes the words of the rows written before the trigger, on a database of its own
  # whose tables belong to a role that row level security holds back, as the one that migrates in production may
  # be, and with one connection, as `bin/migrate`.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Tejente.Knowledge.Search.Infrastructure.EctoLexicalIndex, as: Index
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.LexicalReference, as: Reference

  @moduletag :postgres

  @before 20_270_124_100_000
  @table 20_270_125_100_000
  @fill 20_270_125_100_001

  setup do
    # the migrator compiles the files again in the same run
    conflicts = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, conflicts) end)

    # dropping a database waits for a checkpoint, slow when other suites write
    config =
      Keyword.merge(Repo.config(),
        database: Repo.config()[:database] <> "_words",
        timeout: 60_000
      )

    owner = "words_owner_#{System.unique_integer([:positive])}_#{System.os_time(:millisecond)}"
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
      role: owner,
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

    Repo.query!("ALTER TABLE knowledge.lexical_index OWNER TO #{owner}")

    # and, as that role in an instance, what it creates the app role reads and writes
    Repo.query!(
      "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA knowledge " <>
        "GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tejente_app"
    )
  end

  defp migrate(repo, version),
    do:
      Ecto.Migrator.run(Repo, Ecto.Migrator.migrations_path(Repo), :up,
        to: version,
        dynamic_repo: repo,
        migration_lock: false,
        log: false
      )

  # rows written before the table of words is there
  defp old_rows(network, count) do
    Repo.query!(
      """
      INSERT INTO knowledge.lexical_index (network_id, id, area, kind, text, meta, claim_id, origin)
      SELECT $1, 'c' || n, 'a', 'claim', 'the wall number' || n || ' is checked', '{}', 'c' || n, 'text'
        FROM generate_series(1, $2::int) n
      """,
      [network, count]
    )

    # a row from before phrasings had their own claim and origin, and one with no word
    Repo.query!(
      """
      INSERT INTO knowledge.lexical_index (network_id, id, text, meta)
      VALUES ($1, 'old', 'an old row', '{}'), ($1, 'empty', '', '{}')
      """,
      [network]
    )
  end

  defp assert_filled do
    assert Reference.words() == Reference.expected_words()

    %{rows: forced} =
      Repo.query!("""
      SELECT DISTINCT relforcerowsecurity FROM pg_class
       WHERE oid IN ('knowledge.lexical_index'::regclass, 'knowledge.lexical_words'::regclass)
      """)

    assert forced == [[true]]
  end

  defp pending,
    do:
      Repo.query!("SELECT network_id, id FROM knowledge.lexical_words_pending ORDER BY 1, 2").rows

  # what the search of `network` answers, checked against the query on `lexical_index`
  defp found(network, question) do
    answer = Index.search(Scope.new(network, nil), question, 10, %{})
    assert answer == Reference.search(network, question, 10, %{}), question
    answer
  end

  defp fill_again(repo) do
    Ecto.Migrator.run(Repo, Ecto.Migrator.migrations_path(Repo), :down,
      step: 1,
      dynamic_repo: repo,
      migration_lock: false,
      log: false
    )

    migrate(repo, @fill)
  end

  test "PF44 a text the fill cannot write does not stop it: it is listed, warned of and found",
       %{owner: owner} do
    old_rows("n1", 700)
    old_rows("n2", 3)
    # an old row whose entry is larger than a btree takes: `lexical_index` held it
    word = letters(2047)

    Repo.query!(
      "INSERT INTO knowledge.lexical_index (network_id, id, area, text, meta) VALUES ('n2', 'toolong', $1, $2, '{}')",
      [letters(700), word <> " beam"]
    )

    assert migrate(owner, @table) == [@table]
    assert Reference.words() == []

    # and a row that a constraint made here keeps out
    Repo.query!(
      "ALTER TABLE knowledge.lexical_words ADD CONSTRAINT stop CHECK (word <> 'number700')"
    )

    log = capture_log(fn -> assert migrate(owner, @fill) == [@fill] end)

    assert log =~ "2 row(s) of knowledge.lexical_index have no words"
    assert log =~ ~s|network "n1": 1 row(s), ids c700; last error 23514:|
    assert log =~ ~s|network "n2": 1 row(s), ids toolong; last error 54000: index row size|
    refute log =~ word
    refute log =~ "the wall"
    assert pending() == [["n1", "c700"], ["n2", "toolong"]]
    assert length(Reference.words()) > 700 * 4

    assert found("n2", "beam") == [%{id: "toolong", score: 1}]
    assert found("n2", word) == [%{id: "toolong", score: 1}]
    assert [%{score: 3}] = found("n1", "the wall number700") |> Enum.filter(&(&1.id == "c700"))
    assert found("n1", "beam") == []

    # run again, a row that can be written now leaves the list, and the other is warned of again
    Repo.query!("ALTER TABLE knowledge.lexical_words DROP CONSTRAINT stop")
    log = capture_log(fn -> assert fill_again(owner) == [@fill] end)
    assert log =~ "1 row(s) of knowledge.lexical_index have no words"
    assert pending() == [["n2", "toolong"]]

    # saved again well it leaves the list
    Repo.query!("UPDATE knowledge.lexical_index SET area = 'a' WHERE id = 'toolong'")
    assert pending() == []
    assert found("n2", "beam") == [%{id: "toolong", score: 1}]
    assert_filled()
  end

  test "PF44 a text held by a write through every try is listed, and found once it commits",
       %{config: config, owner: owner} do
    fill = Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.LexicalWordsFill
    Application.put_env(:tejente_knowledge, fill, held_tries: 1)
    on_exit(fn -> Application.delete_env(:tejente_knowledge, fill) end)

    old_rows("n1", 600)
    assert migrate(owner, @table) == [@table]
    gate_at("number1")

    gate = write(start(:gate, config, []), ["SELECT pg_advisory_xact_lock(7)"])
    writer = start(:writer, config, [])

    log =
      capture_log(fn ->
        migration = Task.async(fn -> migrate(owner, @fill) end)
        # the first batch waits at the gate: `c98` and `c99` are of the second, not locked yet
        wait_until(fn -> waiting() > 0 end)

        holding =
          write(writer, [
            "UPDATE knowledge.lexical_index SET text = 'other words' WHERE id = 'c98'",
            "UPDATE knowledge.lexical_index SET text = 'held words' WHERE id = 'c99'"
          ])

        commit(gate)
        assert Task.await(migration, 30_000) == [@fill]

        # the one try went on `c98`, so `c99` was skipped without waiting
        assert pending() == [["n1", "c98"], ["n1", "c99"]]
        assert [%{id: "c99"}] = found("n1", "number99")
        commit(holding)
      end)

    assert log =~ ~s|network "n1": 2 row(s), ids c98, c99; last error 55P03:|
    refute log =~ "held words"

    # the write was under way while the row was listed: it is written and listed, and answered once
    assert found("n1", "number99") == []
    assert found("n1", "held") == [%{id: "c99", score: 1}]

    Repo.query!("UPDATE knowledge.lexical_index SET text = 'held again' WHERE id = 'c99'")
    Repo.query!("DELETE FROM knowledge.lexical_index WHERE id = 'c98'")
    assert pending() == []

    Repo.query!("DELETE FROM knowledge.lexical_index WHERE id = 'c99'")
    assert found("n1", "held again") == []
    assert_filled()
  end

  test "PF44 a listed text held by a write does not stop the fill when it is run again",
       %{config: config, owner: owner} do
    fill = Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.LexicalWordsFill
    Application.put_env(:tejente_knowledge, fill, held_tries: 1)
    on_exit(fn -> Application.delete_env(:tejente_knowledge, fill) end)

    # a fill that stopped after listing `c98`, which has no words, and `c99`, which has them
    old_rows("n1", 600)
    assert migrate(owner, @table) == [@table]
    Repo.query!("UPDATE knowledge.lexical_index SET text = 'written before' WHERE id = 'c99'")
    Repo.query!("INSERT INTO knowledge.lexical_words_pending VALUES ('n1', 'c98'), ('n1', 'c99')")

    gate_at("number1")
    gate = write(start(:gate, config, []), ["SELECT pg_advisory_xact_lock(7)"])
    writer = start(:writer, config, [])

    capture_log(fn ->
      migration = Task.async(fn -> migrate(owner, @fill) end)
      wait_until(fn -> waiting() > 0 end)

      # the trigger takes both out of the list, and the write does not commit
      holding =
        write(writer, [
          "UPDATE knowledge.lexical_index SET text = 'held one' WHERE id = 'c98'",
          "UPDATE knowledge.lexical_index SET text = 'held two' WHERE id = 'c99'"
        ])

      commit(gate)
      assert Task.await(migration, 30_000) == [@fill]
      assert pending() == [["n1", "c98"], ["n1", "c99"]]
      assert found("n1", "written") == [%{id: "c99", score: 1}]
      commit(holding)
    end)

    assert pending() == []
    assert found("n1", "held") |> Enum.map(& &1.id) |> Enum.sort() == ["c98", "c99"]
    assert_filled()
  end

  test "PF44 an error that is not of a row stops the fill",
       %{owner: owner, role: role} do
    old_rows("n1", 3)
    assert migrate(owner, @table) == [@table]
    Repo.query!("REVOKE INSERT ON knowledge.lexical_words FROM #{role}")

    assert_raise Postgrex.Error, ~r/permission denied/, fn -> migrate(owner, @fill) end
    assert pending() == []

    Repo.query!("GRANT INSERT ON knowledge.lexical_words TO #{role}")
    assert migrate(owner, @fill) == [@fill]
    assert_filled()
  end

  # makes the insert of `word` wait for the advisory lock 7
  defp gate_at(word) do
    Repo.query!("""
    CREATE FUNCTION public.gate() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      IF NEW.word = '#{word}' THEN PERFORM pg_advisory_xact_lock(7); END IF;
      RETURN NEW;
    END $$
    """)

    Repo.query!(
      "CREATE TRIGGER gate BEFORE INSERT ON knowledge.lexical_words FOR EACH ROW EXECUTE FUNCTION public.gate()"
    )
  end

  # it waits for real locks, some 5 s: out of the default run (`--include timing`)
  @tag :timing
  test "PF44 the release before holds its writes longer than a try of each step, and no old word is left",
       %{
         config: config,
         owner: owner
       } do
    old_rows("n1", 600)
    writer = start(:writer, config, [])

    # making the trigger gives up its turn while a write is under way, so the writes behind it go on
    writing = write(writer, ["UPDATE knowledge.lexical_index SET text = 'early' WHERE id = 'c1'"])
    migration = Task.async(fn -> migrate(owner, @table) end)
    wait_until(fn -> waiting() > 0 end)
    wait_until(fn -> waiting() == 0 end)
    assert table() == nil
    Repo.query!("UPDATE knowledge.lexical_index SET text = 'meanwhile' WHERE id = 'c2'")
    commit(writing)
    assert Task.await(migration, 30_000) == [@table]

    # the writes are under way, not committed, when the fill reaches their rows
    writing =
      write(writer, [
        "UPDATE knowledge.lexical_index SET text = 'rewritten' WHERE id = 'c5'",
        "UPDATE knowledge.lexical_index SET area = 'b' WHERE id = 'c6'",
        "DELETE FROM knowledge.lexical_index WHERE id = 'c7'"
      ])

    migration = Task.async(fn -> migrate(owner, @fill) end)
    wait_until(fn -> waiting() > 0 end)
    wait_until(fn -> waiting() == 0 end)
    commit(writing)

    assert Task.await(migration, 30_000) == [@fill]
    assert_filled()
    assert pending() == []
    assert Enum.any?(Reference.words(), &match?(["n1", "rewritten", _, "c5" | _], &1))
  end

  # a transaction of the release before that stays open until `commit/1`
  defp write(writer, statements) do
    test = self()

    task =
      Task.async(fn ->
        Repo.put_dynamic_repo(writer)

        Repo.transaction(fn ->
          Enum.each(statements, &Repo.query!/1)
          send(test, :written)
          receive do: (:commit -> :ok)
        end)
      end)

    assert_receive :written, 5_000
    task
  end

  defp commit(writing) do
    send(writing.pid, :commit)
    Task.await(writing)
  end

  defp table,
    do: Repo.query!("SELECT to_regclass('knowledge.lexical_words')::text").rows |> hd() |> hd()

  # random letters do not compress
  defp letters(length), do: for(_ <- 1..length, into: "", do: <<Enum.random(?a..?z)>>)

  defp waiting do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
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
