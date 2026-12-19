defmodule Tejente.Knowledge.SchedulerJobsTest do
  # BG5 on the scheduler: one node at a time, repeating, surviving a
  # failing job and stopping cleanly. The lock is a PostgreSQL advisory lock, so real connections.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Knowledge.Infrastructure.Scheduler.Ticker
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.InMemory
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    %{w: Tejente.Knowledge.Test.Fixture.setup()}
  end

  defp opts(w, deps), do: [handle: w.env, deps: deps, network_status: InMemory.NetworkStatus]

  test "BG5 only one instance runs a loop at a time", %{w: w} do
    parent = self()
    key = Scheduler.lock_key(:deliver_notices)

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          Repo.query!("SELECT pg_advisory_xact_lock($1::bigint)", [key])
          send(parent, :held)
          receive do: (:release -> :ok)
        end)
      end)

    assert_receive :held
    deps = fn _network -> w.d end

    assert %{status: :locked} = Scheduler.tick(:deliver_notices, opts(w, deps))
    send(holder.pid, :release)
    Task.await(holder)
    assert %{status: :ran} = Scheduler.tick(:deliver_notices, opts(w, deps))
  end

  test "BG5 repeats, survives a failing job and stops cleanly", %{w: w} do
    parent = self()

    broken = fn _network ->
      send(parent, :ran)
      raise "expiry is broken"
    end

    {:ok, ticker} = Ticker.start_link({:expire_claims, 20, opts(w, broken)})
    Process.sleep(300)
    assert Process.alive?(ticker)

    GenServer.stop(ticker)
    runs = count_runs()
    Process.sleep(100)

    assert runs > 1
    assert count_runs() == 0
  end

  defp count_runs(n \\ 0) do
    receive do
      :ran -> count_runs(n + 1)
    after
      0 -> n
    end
  end
end
