defmodule TejenteWeb.BenchQueriesTest do
  @moduledoc """
  SPRINT-156 (PF9, PF10): the seed and the report of the plans, small, in a `_bench` database of its own on
  the server of the tests, and what the script that runs it in a container refuses. No container is started.
  """
  use ExUnit.Case, async: false

  alias TejenteWeb.Test.{Bench, BenchReport, McpHelpers}

  @moduletag capture_log: true

  @script Path.expand("../../../../scripts/bench_queries.sh", __DIR__)

  setup_all do
    McpHelpers.use_disk_vault()
    :ok
  end

  test "PF9 the seed refuses a database whose name does not end in _bench" do
    for name <- ["tejente_dev", "tejente_test", "bench_data", "x_bench; DROP DATABASE y", nil] do
      assert_raise ArgumentError, ~r/refused/, fn ->
        Bench.run(database: name, size: :tiny)
      end
    end

    # and the SQL itself, run by hand on another database
    [guard | _] =
      File.read!(Path.expand("../support/bench/seed.sql", __DIR__)) |> String.split(~r/^--;$/m)

    repo = Tejente.Knowledge.Shared.Infrastructure.Repo
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(repo)

    assert_raise Postgrex.Error, ~r/ends in _bench/, fn -> repo.query!(guard) end
  end

  @tag timeout: 120_000
  test "PF9 PF10 a small network is seeded, and what its operations read is explained as tejente_app" do
    database =
      "tejente_test#{System.get_env("TEST_DB_SUFFIX")}#{System.get_env("MIX_TEST_PARTITION")}" <>
        "_#{System.pid()}_bench"

    report = Bench.run(database: database, size: :tiny)

    assert report.rows["claims"].network > 2_000
    assert report.rows["events"].network > 3_000
    assert report.rows["vector_index"].network > 200

    for operation <- report.operations do
      assert {operation.name, operation.status} == {operation.name, ":ok"}
    end

    # the role and network read in the session that sent each query, and again in the one that explains it
    knowledge = Enum.filter(report.queries, &(&1.sql =~ "FROM knowledge." and &1.error == nil))
    assert length(knowledge) > 30

    for query <- knowledge, not instance_query?(query) do
      assert {query.n, query.role} == {query.n, "tejente_app"}
      assert query.network in [report.network, "bench-small-1"]
    end

    assert [] == for(q <- report.queries, q.error, do: {q.sql, q.error})
    assert Enum.any?(report.queries, &(&1.rows_read > 0 and &1.buffers > 0))

    assert [rare, works] = report.indexes_under_rls
    assert rare.owner_contrast.forced.indexes == ["lexical_index_tsv"]
    assert rare.product.forced.indexes == []
    assert rare.product.forced.role == "tejente_app"

    # PF43: the search by words enters the index of the table of words as the app role
    searches = Enum.filter(report.queries, &(&1.sql =~ "FROM knowledge.lexical_words"))
    assert searches != []
    for query <- searches, do: assert(query.role == "tejente_app")

    # the works not linked yet are what `data @>` still asks (PF19); the others come from `work_claims`
    assert "bench_work_items_data" in works.owner_contrast.forced.indexes
    refute "bench_work_items_data" in works.product.forced.indexes

    text = BenchReport.text(report)
    assert text =~ "slowest first"
    assert text =~ "jsonb @> jsonb | jsonb_contains | false"
    assert JSON.encode!(report)
  end

  test "PF10 only a plain read is run by EXPLAIN ANALYZE" do
    assert BenchReport.analyzable?("SELECT data FROM knowledge.claims WHERE id = $1")

    for sql <- [
          "SELECT data FROM knowledge.claims WHERE id = $1 FOR UPDATE",
          "SELECT data FROM knowledge.claims c FOR UPDATE OF c",
          "SELECT nextval('x') FROM knowledge.claims",
          "SELECT pg_advisory_xact_lock(1) FROM knowledge.claims",
          "WITH gone AS (DELETE FROM knowledge.claims RETURNING id) SELECT id FROM gone",
          "UPDATE knowledge.claims SET state = 'x' FROM knowledge.gaps"
        ] do
      refute BenchReport.analyzable?(sql)
    end
  end

  test "PF11 with no Docker engine answering the script says so and starts nothing" do
    {output, status} =
      System.cmd("bash", [@script, "--size", "small"],
        env: [{"DOCKER_HOST", "tcp://127.0.0.1:1"}],
        stderr_to_stdout: true
      )

    assert status != 0
    # a machine without the docker CLI says that instead, which is as clear
    assert output =~ "no Docker engine answers" or output =~ "docker is not installed"
    assert output =~ "nothing was started"
  end

  test "PF9 the script refuses a database whose name does not end in _bench" do
    {output, status} =
      System.cmd("bash", [@script, "--database", "tejente_dev"], stderr_to_stdout: true)

    assert status != 0
    assert output =~ "ends in _bench"
  end

  @tag :tmp_dir
  test "PF11 interrupted while the container is being created, the script removes it", %{
    tmp_dir: dir
  } do
    for {signal, expected, writes_cid?} <- [{"INT", 130, true}, {"TERM", 143, false}] do
      {status, calls} = interrupt_create(Path.join(dir, signal), signal, writes_cid?)

      assert status == expected
      assert calls =~ "rm -f -v fakeid"
      # by the id when `docker create` wrote it, else by this run's own name and label
      assert calls =~ "ps -aq" != writes_cid?
    end
  end

  # The script with a `docker` and a `mix` of the test: `create` takes a second to answer, as when the engine
  # already has the container and the client has not said which.
  defp interrupt_create(dir, signal, writes_cid?) do
    File.mkdir_p!(dir)
    calls = Path.join(dir, "calls")
    write = if writes_cid?, do: ~s(echo fakeid >"$3"), else: "exit 1"

    fake(dir, "mix", "exit 0")

    fake(dir, "docker", """
    echo "$*" >>"#{calls}"
    case "$1" in
      create) sleep 1; #{write} ;;
      ps) echo fakeid ;;
    esac
    """)

    port =
      Port.open({:spawn_executable, System.find_executable("bash")}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: [@script, "--size", "small", "--out", Path.join(dir, "out")],
        env: [{~c"PATH", String.to_charlist("#{dir}:#{System.get_env("PATH")}")}]
      ])

    {:os_pid, pid} = Port.info(port, :os_pid)
    wait_for(fn -> File.read(calls) |> elem(1) |> to_string() =~ "create " end, 200)
    System.cmd("kill", ["-#{signal}", "#{pid}"])

    assert_receive {^port, {:exit_status, status}}, 15_000
    {status, File.read!(calls)}
  end

  defp fake(dir, name, body) do
    path = Path.join(dir, name)
    File.write!(path, "#!/bin/sh\n" <> body <> "\n")
    File.chmod!(path, 0o755)
  end

  defp wait_for(done?, tries) do
    cond do
      done?.() -> :ok
      tries == 0 -> flunk("the script did not get to `docker create`")
      true -> Process.sleep(50) && wait_for(done?, tries - 1)
    end
  end

  # the start check of the embedding model reads across networks
  defp instance_query?(query), do: query.sql =~ "DISTINCT model" or query.sql =~ "pg_attribute"
end
