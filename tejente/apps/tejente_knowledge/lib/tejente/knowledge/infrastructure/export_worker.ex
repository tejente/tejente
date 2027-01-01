defmodule Tejente.Knowledge.Infrastructure.ExportWorker do
  @moduledoc """
  The background process of the exports of whole networks (ADR-157). It is not one of the scheduler: a
  suspended network takes an export too, and one may last longer than a tick may. Each round it sweeps what is
  over and, when none is running on this node, starts the oldest export that no server holds, in a task. The
  lease of the export keeps two servers from preparing one; the read of the database waits for a turn of
  `Scheduler.Gate`, as the other background processes (TN14).

  `config :tejente_knowledge, #{inspect(__MODULE__)}, interval: ms, deps: {module, function}`; an interval of 0
  (or none) leaves it off.
  """
  use GenServer

  alias Tejente.Knowledge.Exports.Application.{Prepare, Sweep, Workspace}
  alias Tejente.Knowledge.Infrastructure.Scheduler.Gate
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.SystemClock

  require Logger

  def start_link(config), do: GenServer.start_link(__MODULE__, config, name: __MODULE__)

  @doc """
  One round: sweeps every network with something over and prepares the first export waiting that can be worked
  on, in the calling process. `deps` builds the `Deps` of a network and `store` is where the exports are.
  """
  @spec round((String.t() -> term()), module(), keyword()) :: :ok
  def round(deps, store, opts \\ []) do
    %{prepare: prepare} = sweep(deps, store)

    prepare_first(deps, prepare, opts)
  end

  defp sweep(deps, store) do
    :ok = Workspace.sweep()
    pending = store.pending(SystemClock.now(Scope.new("_instance")))

    Enum.each(pending.sweep, fn network ->
      safely(network, fn -> Sweep.run(deps.(network)) end)
    end)

    pending
  end

  # the oldest one that can be worked on: one whose network cannot be composed, or that another server has,
  # does not keep the others waiting
  defp prepare_first(deps, pending, opts) do
    _taken =
      Enum.find(pending, fn {network, id} ->
        safely(network, fn -> Prepare.run(deps.(network), id, opts) end) == :ok
      end)

    :ok
  end

  # what fails in one network does not stop the others; an export is taken again once its lease ends
  defp safely(network, fun) do
    fun.()
  rescue
    error ->
      Logger.error("export work failed for network #{network}: #{Exception.message(error)}")

      :error
  end

  @impl true
  def init(config) do
    {m, f} = Keyword.fetch!(config, :deps)
    {:ok, tasks} = Task.Supervisor.start_link()

    state = %{
      interval: Keyword.fetch!(config, :interval),
      deps: &apply(m, f, [&1]),
      store:
        Keyword.get(config, :store, Tejente.Knowledge.Exports.Infrastructure.EctoExportStore),
      tasks: tasks,
      running: nil
    }

    Process.send_after(self(), :tick, state.interval)
    {:ok, state}
  end

  @impl true
  def handle_info(:tick, state) do
    state = run(state)
    Process.send_after(self(), :tick, state.interval)
    {:noreply, state}
  end

  def handle_info({ref, _result}, %{running: ref} = state) do
    Process.demonitor(ref, [:flush])
    {:noreply, %{state | running: nil}}
  end

  def handle_info({:DOWN, ref, _, _, _}, %{running: ref} = state),
    do: {:noreply, %{state | running: nil}}

  def handle_info(_message, state), do: {:noreply, state}

  defp run(state) do
    case {sweep(state.deps, state.store), state.running} do
      {%{prepare: [_ | _] = pending}, nil} ->
        deps = state.deps

        task =
          Task.Supervisor.async_nolink(state.tasks, fn ->
            prepare_first(deps, pending, turn: &Gate.run/1)
          end)

        %{state | running: task.ref}

      _ ->
        state
    end
  rescue
    # a database that does not answer now is asked again at the next tick
    error ->
      Logger.error("export work not looked at: #{Exception.message(error)}")
      state
  end
end
