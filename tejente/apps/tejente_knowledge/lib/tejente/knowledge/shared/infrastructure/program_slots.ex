defmodule Tejente.Knowledge.Shared.Infrastructure.ProgramSlots do
  @moduledoc """
  Few external programs at once (ADR-099). Who finds every slot taken waits its turn and gets `:busy`
  when the wait is over, so no request waits for ever. A slot is held by a process and is free again
  when that process ends, however it ends. When it starts, what a stopped server left in the folder of
  the temporary files is removed; the folders of this same process only the first time since the node
  booted, since later ones may be in use.
  """
  use GenServer

  alias Tejente.Knowledge.Shared.Infrastructure.ProgramRunner

  @slots 2

  def start_link(opts),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "Takes a slot for the calling process, waiting at most `wait` milliseconds."
  @spec acquire(GenServer.server(), non_neg_integer()) :: :ok | :busy
  def acquire(server \\ __MODULE__, wait), do: GenServer.call(server, {:acquire, wait}, :infinity)

  @impl true
  def init(opts) do
    if Keyword.get(opts, :sweep, true), do: sweep(opts)
    {:ok, %{slots: Keyword.get(opts, :slots, @slots), held: MapSet.new(), waiting: []}}
  end

  defp sweep(opts) do
    boot = Keyword.get(opts, :boot, __MODULE__)
    first? = not :persistent_term.get(boot, false)
    base = Keyword.get_lazy(opts, :tmp_dir, &ProgramRunner.tmp_dir/0)
    ProgramRunner.sweep(base, own: first?)
    :persistent_term.put(boot, true)
  end

  @impl true
  def handle_call({:acquire, wait}, {pid, _} = from, state) do
    monitor = Process.monitor(pid)

    if MapSet.size(state.held) < state.slots do
      {:reply, :ok, %{state | held: MapSet.put(state.held, monitor)}}
    else
      Process.send_after(self(), {:give_up, monitor}, wait)
      {:noreply, %{state | waiting: state.waiting ++ [{monitor, from}]}}
    end
  end

  @impl true
  def handle_info({:give_up, monitor}, state) do
    case List.keytake(state.waiting, monitor, 0) do
      {{^monitor, from}, waiting} ->
        Process.demonitor(monitor, [:flush])
        GenServer.reply(from, :busy)
        {:noreply, %{state | waiting: waiting}}

      nil ->
        {:noreply, state}
    end
  end

  def handle_info({:DOWN, monitor, :process, _, _}, state) do
    state = %{state | waiting: List.keydelete(state.waiting, monitor, 0)}

    if MapSet.member?(state.held, monitor),
      do: {:noreply, next(%{state | held: MapSet.delete(state.held, monitor)})},
      else: {:noreply, state}
  end

  defp next(%{waiting: [{monitor, from} | waiting]} = state) do
    GenServer.reply(from, :ok)
    %{state | held: MapSet.put(state.held, monitor), waiting: waiting}
  end

  defp next(state), do: state
end
