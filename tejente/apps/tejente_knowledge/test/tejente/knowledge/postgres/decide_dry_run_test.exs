defmodule Tejente.Knowledge.Postgres.DecideDryRunTest do
  # PostgreSQL only (SPRINT-140): a simulation leaves every table of the schema as it was.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.DryRunWorld, as: World
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  # what a simulated approval does spend
  @meters ~w(usage_log ai_usage_log)

  setup_all do: Postgres.real_connections()

  setup do
    w = Postgres.world()
    %{w: w, ids: World.build(w)}
  end

  defp tables do
    """
    SELECT table_name FROM information_schema.tables
    WHERE table_schema = 'knowledge' AND table_type = 'BASE TABLE' ORDER BY 1
    """
    |> Repo.query!()
    |> Map.fetch!(:rows)
    |> List.flatten()
    |> Kernel.--(@meters)
  end

  defp snapshot do
    Map.new(tables(), fn table ->
      rows = Repo.query!("SELECT to_jsonb(t)::text FROM knowledge.#{table} t ORDER BY 1").rows
      {table, rows}
    end)
  end

  defp decide(w, actor, cmd) do
    {:ok, %{results: [item]}} = Decide.run(w.d, actor, Map.put(cmd, :request_id, req()))
    item
  end

  test "DE10 no table changes after a simulation of each action", %{w: w, ids: ids} do
    before = snapshot()

    # the comparison reads the rows: an empty picture would agree with anything
    for table <- ~w(claims edges gaps disputes events notice_outbox vector_index lexical_index
                    question_cache) do
      assert before[table] != [], "#{table} is empty"
    end

    for {label, actor, cmd} <- World.decisions(ids) do
      item = decide(w, actor, Map.put(cmd, :dry_run, true))
      assert item.ok, "#{label}: #{inspect(item)}"

      after_ = snapshot()
      changed = for {table, rows} <- after_, rows != before[table], do: table
      assert changed == [], "#{label} changed #{inspect(changed)}"
    end
  end

  test "DE11 deciding afterwards says the same and does change the tables", %{w: w, ids: ids} do
    {_, actor, cmd} = Enum.find(World.decisions(ids), &(elem(&1, 0) == "approve a move"))
    simulated = decide(w, actor, Map.put(cmd, :dry_run, true))
    before = snapshot()
    assert decide(w, actor, cmd) == simulated

    after_ = snapshot()
    assert after_["claims"] != before["claims"]
    # the phrasings of the moved claim are carried outside the transaction handle
    assert after_["question_cache"] != before["question_cache"]
  end
end
