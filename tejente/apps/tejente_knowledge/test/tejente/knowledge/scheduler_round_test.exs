defmodule Tejente.Knowledge.SchedulerRoundTest do
  # PF13: the ticks of a round share the configuration of each network. A clock the test moves; no timers.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Infrastructure.Scheduler.{Round, Ticker}
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Shared.Domain.Scope

  setup do
    clock = start_supervised!({Agent, fn -> 0 end})
    loads = start_supervised!(%{id: :loads, start: {Agent, :start_link, [fn -> 0 end]}})
    round = start_supervised!({Round, name: nil, clock: fn -> Agent.get(clock, & &1) end})
    %{round: round, clock: clock, loads: loads, load: loader(loads)}
  end

  # deps that say which load made them
  defp loader(loads) do
    fn network ->
      n = Agent.get_and_update(loads, &{&1 + 1, &1 + 1})
      %Deps{scope: Scope.new(network), config: %{load: n}}
    end
  end

  defp number(deps), do: deps.config.load
  defp at(context, ms), do: Agent.update(context.clock, fn _ -> ms end)
  defp ask(c, network \\ "acme", load \\ nil), do: Round.deps(c.round, network, load || c.load)

  # a tick of the round, alive until told to stop
  defp member(round) do
    test = self()

    {pid, ref} =
      spawn_monitor(fn ->
        Round.during(round, fn ->
          send(test, {:joined, self()})
          receive do: (:stop -> :ok)
        end)
      end)

    assert_receive {:joined, ^pid}
    {pid, ref}
  end

  defp stop({pid, ref}) do
    send(pid, :stop)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}
  end

  test "PF13 who asks during a round gets the configuration loaded once", c do
    member(c.round)

    assert number(ask(c)) == 1
    assert number(ask(c)) == 1
    assert number(ask(c, "globex")) == 2
  end

  test "PF13 a configuration loaded more than 30 s ago is loaded again", c do
    member(c.round)
    assert number(ask(c)) == 1

    at(c, 30_000)
    assert number(ask(c)) == 1

    at(c, 30_001)
    assert number(ask(c)) == 2
    assert number(ask(c)) == 2
  end

  test "PF13 the age counts from before the load", c do
    member(c.round)

    slow = fn network ->
      at(c, 20_000)
      c.load.(network)
    end

    assert number(ask(c, "acme", slow)) == 1

    at(c, 30_001)
    assert number(ask(c)) == 2
  end

  test "PF13 who got a shared configuration can ask for the one of now", c do
    member(c.round)
    first = ask(c)
    second = ask(c)

    # the one who loaded it has it already
    assert number(Deps.current(first)) == 1
    assert number(Deps.current(second)) == 2
    # and it does not replace what the others share
    assert number(ask(c)) == 1
  end

  test "PF13 a load that fails is not shared", c do
    member(c.round)

    assert_raise RuntimeError, "down", fn -> ask(c, "acme", fn _ -> raise "down" end) end
    assert number(ask(c)) == 1
  end

  # asks from another process, which tells the answer
  defp later_ask(c, load) do
    test = self()
    spawn(fn -> send(test, {:got, self(), ask(c, "acme", load)}) end)
  end

  # a load that waits to be told what to do
  defp held do
    test = self()

    fn _network ->
      send(test, {:loading, self()})

      receive do
        :fail -> raise "down"
        {:answer, deps} -> deps
      end
    end
  end

  defp answer(load, network \\ "acme"), do: {:answer, load.(network)}

  test "PF13 whoever asks while it loads waits for that one load", c do
    member(c.round)
    loader = later_ask(c, held())
    assert_receive {:loading, ^loader}

    waiter = later_ask(c, c.load)
    refute_receive {:got, ^waiter, _}, 50

    send(loader, answer(c.load))
    assert_receive {:got, ^loader, first}
    assert_receive {:got, ^waiter, second}
    assert {number(first), number(second)} == {1, 1}
  end

  @tag :capture_log
  test "PF13 when the load fails or its process dies, one that waited loads", c do
    member(c.round)

    for how <- [:fail, :kill] do
      loader = later_ask(c, held())
      assert_receive {:loading, ^loader}
      waiter = later_ask(c, held())
      refute_receive {:loading, ^waiter}, 50

      if how == :fail, do: send(loader, :fail), else: Process.exit(loader, :kill)

      assert_receive {:loading, ^waiter}
      send(waiter, answer(c.load))
      assert_receive {:got, ^waiter, _}
      :ok = Round.forget(c.round, "acme")
    end
  end

  test "PF13 the round ends with its last tick, also one that died, and keeps nothing", c do
    first = member(c.round)
    second = member(c.round)
    assert number(ask(c)) == 1

    stop(first)
    assert Round.kept(c.round) == ["acme"]

    {pid, ref} = second
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}
    wait_until(fn -> Round.kept(c.round) == [] end)

    member(c.round)
    assert number(ask(c)) == 2
  end

  test "PF13 with no tick under way nothing is kept", c do
    assert number(ask(c)) == 1
    assert number(ask(c)) == 2
    assert Round.kept(c.round) == []
  end

  test "PF13 what is too old to be shared is not kept either", c do
    member(c.round)
    ask(c)

    at(c, 31_000)
    ask(c, "globex")
    assert Round.kept(c.round) == ["globex"]
  end

  test "PF13 a configuration that changed is forgotten, also one that was loading", c do
    member(c.round)
    assert number(ask(c)) == 1
    :ok = Round.forget(c.round, "acme")
    assert number(ask(c)) == 2

    :ok = Round.forget(c.round, "acme")
    loader = later_ask(c, held())
    assert_receive {:loading, ^loader}
    :ok = Round.forget(c.round, "acme")
    send(loader, answer(c.load))
    assert_receive {:got, ^loader, _}
    assert Round.kept(c.round) == []
  end

  test "PF13 the tickers of one interval fall on the same instants" do
    interval = 60_000

    for now <- [-576_460_751_000, -1, 0, 1, 29_999, 30_001, 59_999, 123_456_789] do
      delay = Ticker.delay(now, interval)
      assert Integer.mod(now + delay, interval) == 0
      assert delay >= div(interval, 2)
      assert delay < div(interval * 3, 2)
    end

    # ticks that ended at different moments of a round meet again
    assert 120_000 == 60_010 + Ticker.delay(60_010, interval)
    assert 120_000 == 61_500 + Ticker.delay(61_500, interval)
  end

  defp wait_until(fun, left \\ 100) do
    cond do
      fun.() ->
        :ok

      left == 0 ->
        flunk("never happened")

      true ->
        receive after: (10 -> wait_until(fun, left - 1))
    end
  end
end
