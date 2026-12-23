defmodule TejenteWeb.Setup.Runner do
  @moduledoc """
  One system check at a time on this server (ON6): who asks while one runs waits for it and gets its answer.
  Reloads, tabs and language changes would otherwise queue paid calls without limit. The check runs in a task
  of its own, so it ends even when nobody waits any more.
  """
  use GenServer

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "The answer of `fun`, or of the run already going on. Exits when that run dies."
  @spec run((-> result)) :: result when result: term()
  def run(fun) do
    case GenServer.call(__MODULE__, {:run, fun}, :infinity) do
      {:ok, result} -> result
      :error -> exit(:check_failed)
    end
  end

  @impl true
  def init(nil), do: {:ok, nil}

  @impl true
  def handle_call({:run, fun}, from, nil) do
    %Task{ref: ref} = Task.Supervisor.async_nolink(TejenteWeb.SetupTasks, fun)
    {:noreply, {ref, [from]}}
  end

  def handle_call({:run, _fun}, from, {ref, waiting}), do: {:noreply, {ref, [from | waiting]}}

  @impl true
  def handle_info({ref, result}, {ref, waiting}) do
    Process.demonitor(ref, [:flush])
    answer(waiting, {:ok, result})
  end

  def handle_info({:DOWN, ref, :process, _, _}, {ref, waiting}), do: answer(waiting, :error)

  defp answer(waiting, reply) do
    Enum.each(waiting, &GenServer.reply(&1, reply))
    {:noreply, nil}
  end
end
