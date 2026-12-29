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

    assert [lexical, rare, works] = report.indexes_under_rls
    assert rare.owner_contrast.forced.indexes == ["lexical_index_tsv"]
    assert rare.product.forced.indexes == []
    assert lexical.product.forced.role == "tejente_app"
    assert works.owner_contrast.forced.indexes == ["bench_work_items_data"]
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
    assert output =~ "no Docker engine answers"
    assert output =~ "nothing was started"
  end

  test "PF9 the script refuses a database whose name does not end in _bench" do
    {output, status} =
      System.cmd("bash", [@script, "--database", "tejente_dev"], stderr_to_stdout: true)

    assert status != 0
    assert output =~ "ends in _bench"
  end

  # the start check of the embedding model reads across networks
  defp instance_query?(query), do: query.sql =~ "DISTINCT model" or query.sql =~ "pg_attribute"
end
