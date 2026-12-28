defmodule Tejente.Knowledge.Postgres.DecideDryRunTest do
  # PostgreSQL only (SPRINT-140): a simulation leaves every table of the schema as it was.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, only: [req: 0, link: 3, link: 4]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoUnitOfWork, Repo}
  alias Tejente.Knowledge.Test.DryRunWorld, as: World
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  # what a simulated approval does spend
  @meters ~w(usage_log ai_usage_log)

  defmodule ProbeUow do
    @moduledoc false
    # The real unit of work, asking from another connection, when the work ends and the transaction
    # still holds its locks, which of the claims in `watch/1` it can lock at once.
    def watch(ids), do: Process.put({__MODULE__, :watch}, ids)
    def seen, do: Process.get({__MODULE__, :seen})

    def in_area(scope, area, work), do: in_areas(scope, [area], work)

    def in_areas(scope, areas, work) do
      EctoUnitOfWork.in_areas(scope, areas, fn tx ->
        try do
          work.(tx)
        after
          Process.put({__MODULE__, :seen}, probe(Process.get({__MODULE__, :watch}, [])))
        end
      end)
    end

    # a plain `spawn`: with no `$callers` it takes a connection of its own
    defp probe(ids) do
      parent = self()
      {pid, ref} = spawn_monitor(fn -> send(parent, {self(), Map.new(ids, &{&1, free?(&1)})}) end)

      receive do
        {^pid, free} ->
          Process.demonitor(ref, [:flush])
          free

        {:DOWN, ^ref, :process, ^pid, reason} ->
          raise "probe failed: #{inspect(reason)}"
      after
        5_000 -> raise "probe timed out"
      end
    end

    defp free?(id) do
      sql = "SELECT id FROM knowledge.claims WHERE id = $1 FOR UPDATE NOWAIT"
      {:ok, rows} = Repo.transaction(fn -> Repo.query!(sql, [id]).rows end)
      rows == [[id]]
    rescue
      e in Postgrex.Error ->
        if e.postgres.code == :lock_not_available, do: false, else: reraise(e, __STACKTRACE__)
    end
  end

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

  for dry_run <- [true, false] do
    test "DE10 a merge locks no neighbour it did not lock before (dry_run #{dry_run})",
         %{w: w, ids: ids} do
      # one it relies on and one that depends on it (the claim of a duplicate dispute closed by the merge
      # is locked anyway, by the notice to who reported it)
      relied = World.claim_in(w, "projects", "Glazing is bought in Valencia.")
      link(w, ids.merged, relied)
      neighbours = [relied, ids.frame]

      ProbeUow.watch(neighbours)
      w = %{w | d: %{w.d | uow: ProbeUow}}

      cmd = %{ids: [ids.merged], action: :merge, merge_into: ids.kept, dry_run: unquote(dry_run)}
      assert %{ok: true} = decide(w, "ana", cmd)
      assert ProbeUow.seen() == Map.new(neighbours, &{&1, true})
    end

    test "DE10 an archive locks no neighbour it did not lock before (dry_run #{dry_run})",
         %{w: w, ids: ids} do
      relied = World.claim_in(w, "projects", "Membranes are bought in Valencia.")
      applied = World.claim_in(w, "projects", "The Ruzafa crew applies the membrane.")
      link(w, ids.base, relied)
      link(w, applied, ids.base, :applies)

      ProbeUow.watch([relied, applied, ids.wall])
      w = %{w | d: %{w.d | uow: ProbeUow}}

      cmd = %{ids: [ids.base], action: :archive, reason: "Obsolete.", dry_run: unquote(dry_run)}
      assert %{ok: true} = decide(w, "ana", cmd)
      # the dependent becomes suspect, so its row is taken: the probe does tell a locked one
      assert ProbeUow.seen() == %{relied => true, applied => true, ids.wall => false}
    end
  end
end
