defmodule Tejente.Knowledge.SchedulerGateTest do
  # TN14 (ADR-127): the periodic processes take turns, so that their locks never hold every connection.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Ecto.Adapters.SQL.Sandbox
  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Knowledge.Infrastructure.Scheduler.{Gate, Ticker}
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory
  alias Tejente.Knowledge.Test.InMemory.Env

  # the share of knowledge in the default budget of 30 (ADR-075)
  @default_pool 15

  describe "with real connections" do
    @describetag :postgres

    setup do
      production_pool(@default_pool)
      w = Fixture.setup()

      for id <- ["globex", "initech"] do
        Env.add_network(w.env, id, %{areas: Fixture.areas(), actors: Fixture.actors()})
      end

      %{w: w}
    end

    test "TN14 every process ticks at once with the default pool and every network is run", %{
      w: w
    } do
      count_runs()
      gate = start_supervised!({Gate, slots: Scheduler.limits(@default_pool).slots, name: nil})

      # as in production: each run needs a connection of its own, besides the one of the lock
      deps = fn network ->
        Repo.query!("SELECT pg_sleep(0.05)")
        InMemory.deps(w.env, network)
      end

      opts = [deps: deps, handle: w.env, network_status: InMemory.NetworkStatus, gate: gate]

      log =
        capture_log(fn ->
          tickers =
            for process <- Scheduler.processes() do
              start_supervised!({Ticker, {process, :timer.hours(1), opts}}, id: process)
            end

          Enum.each(tickers, &send(&1, :tick))
          Enum.each(tickers, &:sys.get_state(&1, 60_000))
        end)

      refute log =~ "connection not available"
      refute log =~ "failed for network"

      for process <- Scheduler.processes(), network <- ["acme", "globex", "initech"] do
        assert_received {:run, ^process, ^network}
      end
    end
  end

  test "TN14 no more than the slots work at once, and who waits goes in order" do
    gate = start_supervised!({Gate, slots: 2, name: nil})
    [a, b, c, d] = for name <- [:a, :b, :c, :d], do: worker(gate, name)

    assert_receive {:in, :a}
    assert_receive {:in, :b}
    refute_receive {:in, _}, 50

    send(b, :leave)
    assert_receive {:in, :c}
    refute_receive {:in, :d}, 50
    send(a, :leave)
    assert_receive {:in, :d}
    for pid <- [c, d], do: send(pid, :leave)
  end

  test "TN14 a process that dies gives its turn back, working or waiting" do
    gate = start_supervised!({Gate, slots: 1, name: nil})
    [a, b, _c] = for name <- [:a, :b, :c], do: worker(gate, name)
    assert_receive {:in, :a}

    kill(b)
    kill(a)
    assert_receive {:in, :c}
    refute_received {:in, :b}
  end

  test "TN14 what raises gives its turn back" do
    gate = start_supervised!({Gate, slots: 1, name: nil})
    assert_raise RuntimeError, fn -> Gate.run(gate, fn -> raise "no" end) end
    assert Gate.run(gate, fn -> :next end) == :next
  end

  test "TN14 the limits leave connections free for the rest, whatever the pool" do
    assert Scheduler.limits(15) == %{slots: 3, networks_at_once: 2}
    assert Scheduler.limits(28) == %{slots: 5, networks_at_once: 2}
    assert Scheduler.limits(2) == %{slots: 1, networks_at_once: 1}

    for pool <- 2..100 do
      %{slots: slots, networks_at_once: networks} = Scheduler.limits(pool)
      assert slots >= 1
      assert slots * (1 + networks) <= pool
      if pool >= 5, do: assert(slots * (1 + networks) <= pool * 0.6)
    end
  end

  # starts in order: the next one asks only once this one is in or in the queue
  defp worker(gate, name) do
    parent = self()

    pid =
      spawn(fn ->
        Gate.run(gate, fn ->
          send(parent, {:in, name})
          receive do: (:leave -> :ok)
        end)
      end)

    wait_until(fn -> Gate.known?(gate, pid) end)
    pid
  end

  defp kill(pid) do
    ref = Process.monitor(pid)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, _, _, _}
  end

  defp wait_until(fun, tries \\ 200) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("it never happened")
      true -> Process.sleep(5) && wait_until(fun, tries - 1)
    end
  end

  defp count_runs do
    parent = self()
    id = "gate-runs-#{System.unique_integer()}"

    :telemetry.attach(
      id,
      [:knowledge, :scheduler, :run, :stop],
      fn _, _, meta, _ -> send(parent, {:run, meta.process, meta.network}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  # The pool of production instead of the sandbox, which leaves a connection with each process that used one
  # for as long as it lives: the tickers alone would take the whole pool.
  defp production_pool(size) do
    :ok = Supervisor.terminate_child(Tejente.Knowledge.Supervisor, Repo)

    on_exit(fn ->
      {:ok, _} = Supervisor.restart_child(Tejente.Knowledge.Supervisor, Repo)
      Sandbox.mode(Repo, :manual)
    end)

    start_supervised!({Repo, pool: DBConnection.ConnectionPool, pool_size: size})
  end
end
