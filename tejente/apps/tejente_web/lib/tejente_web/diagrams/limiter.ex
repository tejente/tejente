defmodule TejenteWeb.Diagrams.Limiter do
  @moduledoc """
  At most two renders at a time (ADR-090): the `resvg` NIF runs on a normal scheduler. Who finds both
  places taken waits its turn, and is refused when the timeout passes. A holder that dies gives its place
  back.
  """
  use GenServer

  alias Tejente.Knowledge.Shared.Domain.DomainError

  @places 2
  @timeout 10_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Runs `fun` in the caller, holding one of the places."
  @spec run((-> result), timeout()) :: result | {:error, DomainError.t()} when result: var
  def run(fun, timeout \\ @timeout) do
    ref = make_ref()

    case GenServer.call(__MODULE__, {:acquire, ref, timeout}, :infinity) do
      :ok ->
        try do
          fun.()
        after
          GenServer.cast(__MODULE__, {:release, ref})
        end

      :busy ->
        {:error,
         DomainError.new(
           :render_busy,
           "The server is drawing other pictures: try again in a few seconds"
         )}
    end
  end

  @impl true
  def init(_opts), do: {:ok, %{held: %{}, waiting: :queue.new()}}

  @impl true
  def handle_call({:acquire, ref, timeout}, {pid, _} = from, state) do
    waiter = %{ref: ref, from: from, monitor: Process.monitor(pid)}

    if map_size(state.held) < @places do
      {:reply, :ok, hold(state, waiter)}
    else
      Process.send_after(self(), {:give_up, ref}, timeout)
      {:noreply, %{state | waiting: :queue.in(waiter, state.waiting)}}
    end
  end

  @impl true
  def handle_cast({:release, ref}, state), do: {:noreply, release(state, &(&1.ref == ref))}

  @impl true
  def handle_info({:give_up, ref}, state) do
    case Enum.find(:queue.to_list(state.waiting), &(&1.ref == ref)) do
      nil ->
        {:noreply, state}

      waiter ->
        Process.demonitor(waiter.monitor, [:flush])
        GenServer.reply(waiter.from, :busy)
        {:noreply, %{state | waiting: :queue.filter(&(&1.ref != ref), state.waiting)}}
    end
  end

  def handle_info({:DOWN, monitor, :process, _, _}, state),
    do: {:noreply, release(state, &(&1.monitor == monitor))}

  defp hold(state, waiter), do: put_in(state.held[waiter.ref], waiter)

  # whoever matches leaves, waiting or holding; a free place goes to the next in line
  defp release(state, match?) do
    waiting = :queue.filter(&(not match?.(&1)), state.waiting)

    case Enum.find(state.held, fn {_, holder} -> match?.(holder) end) do
      nil ->
        %{state | waiting: waiting}

      {ref, holder} ->
        Process.demonitor(holder.monitor, [:flush])
        next(%{held: Map.delete(state.held, ref), waiting: waiting})
    end
  end

  defp next(state) do
    case :queue.out(state.waiting) do
      {{:value, waiter}, waiting} ->
        GenServer.reply(waiter.from, :ok)
        hold(%{state | waiting: waiting}, waiter)

      {:empty, _} ->
        state
    end
  end
end
