defmodule TejenteWeb.NetworkImports.Runner do
  @moduledoc """
  The background process of the imports of whole networks (ADR-158): one at a time on each node, taken with a
  lease, so any server goes on with what another left.

  `config :tejente_web, TejenteWeb.NetworkImports, interval: ms`; 0 (or none) leaves it off.
  """
  use GenServer

  require Logger

  def start_link(interval), do: GenServer.start_link(__MODULE__, interval, name: __MODULE__)

  @impl true
  def init(interval) do
    {:ok, tasks} = Task.Supervisor.start_link()
    Process.send_after(self(), :tick, interval)
    {:ok, %{interval: interval, tasks: tasks, running: nil}}
  end

  @impl true
  def handle_info(:tick, %{running: nil} = state) do
    task = Task.Supervisor.async_nolink(state.tasks, &round_of_work/0)
    {:noreply, tick(%{state | running: task.ref})}
  end

  def handle_info(:tick, state), do: {:noreply, tick(state)}

  def handle_info({ref, _result}, %{running: ref} = state) do
    Process.demonitor(ref, [:flush])
    {:noreply, %{state | running: nil}}
  end

  def handle_info({:DOWN, ref, _, _, _}, %{running: ref} = state),
    do: {:noreply, %{state | running: nil}}

  def handle_info(_message, state), do: {:noreply, state}

  defp tick(state) do
    Process.send_after(self(), :tick, state.interval)
    state
  end

  # a database that does not answer now is asked again at the next tick
  defp round_of_work do
    TejenteWeb.NetworkImports.run_once()
  rescue
    error -> Logger.error("network imports not looked at: #{inspect(error.__struct__)}")
  end
end
