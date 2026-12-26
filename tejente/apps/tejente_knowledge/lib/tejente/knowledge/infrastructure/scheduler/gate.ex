defmodule Tejente.Knowledge.Infrastructure.Scheduler.Gate do
  @moduledoc """
  The turns of the periodic processes (TN14, ADR-127): at most `slots` of them work at once on this node, and
  the others wait here, in order, without a connection. A tick holds one connection for its lock and works on
  others, so ticks that all start together could hold the whole pool and wait for each other.

  Options: `:slots` and `:name` (default this module; `nil` for none). A process that dies, working or
  waiting, gives its turn back.
  """
  use GenServer

  @type gate :: GenServer.server()

  def start_link(opts) do
    case Keyword.get(opts, :name, __MODULE__) do
      nil -> GenServer.start_link(__MODULE__, opts)
      name -> GenServer.start_link(__MODULE__, opts, name: name)
    end
  end

  @doc "Runs `fun` in the calling process when its turn comes, however long that takes."
  @spec run(gate, (-> result)) :: result when result: term
  def run(gate \\ __MODULE__, fun) do
    ref = GenServer.call(gate, :enter, :infinity)

    try do
      fun.()
    after
      GenServer.cast(gate, {:leave, ref})
    end
  end

  @doc "Whether `pid` is working or waiting."
  @spec known?(gate, pid) :: boolean
  def known?(gate, pid), do: GenServer.call(gate, {:known?, pid})

  @impl true
  def init(opts),
    do: {:ok, %{slots: Keyword.fetch!(opts, :slots), working: %{}, waiting: :queue.new()}}

  @impl true
  def handle_call(:enter, {pid, _} = from, state) do
    entry = {Process.monitor(pid), pid, from}
    {:noreply, admit(%{state | waiting: :queue.in(entry, state.waiting)})}
  end

  def handle_call({:known?, pid}, _from, state) do
    waiting = :queue.any(fn {_ref, waiting, _from} -> waiting == pid end, state.waiting)
    {:reply, waiting or pid in Map.values(state.working), state}
  end

  @impl true
  def handle_cast({:leave, ref}, state) do
    Process.demonitor(ref, [:flush])
    {:noreply, forget(state, ref)}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state),
    do: {:noreply, forget(state, ref)}

  def handle_info(_message, state), do: {:noreply, state}

  defp forget(state, ref) do
    waiting = :queue.filter(fn {waiting, _pid, _from} -> waiting != ref end, state.waiting)
    admit(%{state | working: Map.delete(state.working, ref), waiting: waiting})
  end

  defp admit(%{slots: slots, working: working} = state) when map_size(working) >= slots, do: state

  defp admit(state) do
    case :queue.out(state.waiting) do
      {{:value, {ref, pid, from}}, waiting} ->
        GenServer.reply(from, ref)
        admit(%{state | working: Map.put(state.working, ref, pid), waiting: waiting})

      {:empty, _} ->
        state
    end
  end
end
