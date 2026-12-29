defmodule Tejente.Knowledge.Infrastructure.Scheduler.Round do
  @moduledoc """
  The configuration the periodic processes of a node share (PF13, ADR-145): the deps of each network, loaded
  once while ticks are under way or waiting their turn. Only a tick can reach them (`Scheduler.tick/2`):
  requests, screens and MCP calls build their own.

  A round lasts while there is a member (`during/2`): a tick joins before it waits for its turn, and one that
  dies leaves. When the last one leaves, everything is dropped. Meanwhile:

  - deps loaded more than `max_age_ms` (30 s) ago, counted from before their load, are loaded again, and
    are not kept;
  - one load at a time by network: who asks meanwhile waits for it, holding no connection of its own. A load
    that fails, or whose process dies, is not shared: one of those waiting loads;
  - `forget/2` drops a network whose configuration changed, also what is being loaded.

  Who gets deps another loaded gets them with `current` set, to load them again before deciding what cannot
  be taken back (`Deps.current/1`).

  Options: `:name` (default this module; `nil` for none), `:max_age_ms` and `:clock` (`-> ms`, monotonic).
  """
  use GenServer

  alias Tejente.Knowledge.Shared.Application.Deps

  @max_age_ms 30_000

  @type round :: GenServer.server()

  def start_link(opts) do
    case Keyword.get(opts, :name, __MODULE__) do
      nil -> GenServer.start_link(__MODULE__, opts)
      name -> GenServer.start_link(__MODULE__, opts, name: name)
    end
  end

  @doc "Runs `fun` with the calling process as a member of the round."
  @spec during(round, (-> result)) :: result when result: term
  def during(round, fun) do
    ref = GenServer.call(round, :join)

    try do
      fun.()
    after
      GenServer.call(round, {:leave, ref})
    end
  end

  @doc "The deps of `network`: the ones of the round, or else loaded here with `load` and kept for it."
  @spec deps(round, String.t(), (String.t() -> Deps.t())) :: Deps.t()
  def deps(round, network, load) do
    case GenServer.call(round, {:fetch, network}, :infinity) do
      {:shared, deps} -> %{deps | current: fn -> load.(network) end}
      :load -> load_for(round, network, load)
    end
  end

  defp load_for(round, network, load) do
    load.(network)
  catch
    kind, reason ->
      GenServer.cast(round, {:failed, network, self()})
      :erlang.raise(kind, reason, __STACKTRACE__)
  else
    deps ->
      GenServer.cast(round, {:loaded, network, self(), deps})
      deps
  end

  @doc "Drops what is kept of `network`: who asks next loads it."
  @spec forget(round, String.t()) :: :ok
  def forget(round, network), do: GenServer.call(round, {:forget, network})

  @doc "How many members the round has."
  @spec size(round) :: non_neg_integer()
  def size(round), do: GenServer.call(round, :size)

  @doc "The networks whose configuration is kept now."
  @spec kept(round) :: [String.t()]
  def kept(round), do: GenServer.call(round, :kept)

  @impl true
  def init(opts) do
    {:ok,
     %{
       max_age: Keyword.get(opts, :max_age_ms, @max_age_ms),
       clock: Keyword.get(opts, :clock, fn -> System.monotonic_time(:millisecond) end),
       members: MapSet.new(),
       # network => {when its load was asked for, deps}
       kept: %{},
       # network => %{ref, pid, asked, forgotten?, waiting}
       loading: %{},
       timer: nil
     }}
  end

  @impl true
  def handle_call(:join, {pid, _}, state) do
    ref = Process.monitor(pid)
    {:reply, ref, %{state | members: MapSet.put(state.members, ref)}}
  end

  def handle_call({:leave, ref}, _from, state) do
    Process.demonitor(ref, [:flush])
    {:reply, :ok, leave(state, ref)}
  end

  def handle_call({:fetch, network}, {pid, _} = from, state) do
    state = sweep(state)

    case state do
      %{kept: %{^network => {_asked, deps}}} ->
        {:reply, {:shared, deps}, state}

      %{loading: %{^network => load}} ->
        load = %{load | waiting: load.waiting ++ [from]}
        {:noreply, put_in(state.loading[network], load)}

      _ ->
        {:reply, :load, loader(state, network, pid, [])}
    end
  end

  def handle_call({:forget, network}, _from, state) do
    state = %{state | kept: Map.delete(state.kept, network)}

    case state.loading do
      %{^network => load} ->
        {:reply, :ok, put_in(state.loading[network], %{load | forgotten?: true})}

      _ ->
        {:reply, :ok, state}
    end
  end

  def handle_call(:size, _from, state), do: {:reply, MapSet.size(state.members), state}

  def handle_call(:kept, _from, state) do
    state = sweep(state)
    {:reply, Enum.sort(Map.keys(state.kept)), state}
  end

  @impl true
  def handle_cast({:loaded, network, pid, deps}, state) do
    case state.loading do
      %{^network => %{pid: ^pid} = load} ->
        Process.demonitor(load.ref, [:flush])
        state = %{state | loading: Map.delete(state.loading, network)}
        {:noreply, finish(state, network, load, deps)}

      _ ->
        {:noreply, state}
    end
  end

  def handle_cast({:failed, network, pid}, state) do
    case state.loading do
      %{^network => %{pid: ^pid} = load} ->
        Process.demonitor(load.ref, [:flush])
        {:noreply, hand_over(state, network, load.waiting)}

      _ ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Enum.find(state.loading, fn {_network, load} -> load.ref == ref end) do
      {network, load} -> {:noreply, hand_over(state, network, load.waiting)}
      nil -> {:noreply, leave(state, ref)}
    end
  end

  def handle_info(:sweep, state), do: {:noreply, schedule(sweep(%{state | timer: nil}))}

  def handle_info(_message, state), do: {:noreply, state}

  # Kept only for a round under way, and only what may still be shared.
  defp finish(state, network, load, deps) do
    cond do
      load.forgotten? or old?(state, load.asked) ->
        hand_over(state, network, load.waiting)

      true ->
        Enum.each(load.waiting, &GenServer.reply(&1, {:shared, deps}))

        if MapSet.size(state.members) == 0,
          do: state,
          else: schedule(put_in(state.kept[network], {load.asked, deps}))
    end
  end

  # The next one waiting loads; with none, nobody is loading any more.
  defp hand_over(state, network, []),
    do: %{state | loading: Map.delete(state.loading, network)}

  defp hand_over(state, network, [{pid, _} = next | waiting]) do
    GenServer.reply(next, :load)
    loader(state, network, pid, waiting)
  end

  # A waiter that died meanwhile is told by its monitor at once, and the next one takes over.
  defp loader(state, network, pid, waiting) do
    load = %{
      ref: Process.monitor(pid),
      pid: pid,
      asked: state.clock.(),
      forgotten?: false,
      waiting: waiting
    }

    put_in(state.loading[network], load)
  end

  defp leave(state, ref) do
    members = MapSet.delete(state.members, ref)

    if MapSet.size(members) == 0,
      do: %{state | members: members, kept: %{}},
      else: %{state | members: members}
  end

  defp old?(state, asked), do: state.clock.() - asked > state.max_age

  defp sweep(state),
    do: %{state | kept: Map.reject(state.kept, fn {_, {asked, _}} -> old?(state, asked) end)}

  # So that a long round does not keep the networks it is done with.
  defp schedule(%{timer: nil, kept: kept} = state) when map_size(kept) > 0,
    do: %{state | timer: Process.send_after(self(), :sweep, state.max_age)}

  defp schedule(state), do: state
end
