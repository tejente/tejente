defmodule Tejente.Knowledge.Infrastructure.Scheduler.Ticker do
  @moduledoc """
  Ticks one process of the scheduler every `interval` ms (`Process.send_after`), when its turn comes. The
  ticks of one interval fall on the same instants of the node (`delay/2`), so that they make one `Round` and
  share the configuration of each network (PF13). The options are those of `Scheduler.tick/2` and `:gate`,
  the `Gate` that gives the turns.
  """
  use GenServer

  require Logger

  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Knowledge.Infrastructure.Scheduler.{Gate, Round}

  def start_link({process, interval, opts}),
    do: GenServer.start_link(__MODULE__, {process, interval, opts}, name: name(process))

  def name(process),
    do: Module.concat(__MODULE__, process |> Atom.to_string() |> Macro.camelize())

  @impl true
  def init({process, interval, opts}) do
    schedule(interval)
    {:ok, %{process: process, interval: interval, opts: opts}}
  end

  @impl true
  def handle_info(:tick, %{process: process, interval: interval, opts: opts} = state) do
    # the wait is outside the tick: who waits holds no connection
    turn = fn ->
      Gate.run(Keyword.get(opts, :gate, Gate), fn -> Scheduler.tick(process, opts) end)
    end

    # a member of the round from before it waits, so that the round does not end between two turns
    result = if opts[:round], do: Round.during(opts[:round], turn), else: turn.()

    for {network, {:error, reason}} <- result.networks do
      Logger.error("scheduler #{process} failed for network #{network}: #{inspect(reason)}")
    end

    schedule(interval)
    {:noreply, state}
  end

  @doc """
  How long to wait at `now` for the next tick: until the multiple of `interval` nearest to one interval from
  now, so from half of it to one and a half.
  """
  @spec delay(integer(), pos_integer()) :: pos_integer()
  def delay(now, interval),
    do: Integer.floor_div(now + div(interval, 2) + interval - 1, interval) * interval - now

  defp schedule(interval),
    do:
      Process.send_after(
        self(),
        :tick,
        delay(System.monotonic_time(:millisecond), interval)
      )
end
