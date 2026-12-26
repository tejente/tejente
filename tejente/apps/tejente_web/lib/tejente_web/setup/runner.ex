defmodule TejenteWeb.Setup.Runner do
  @moduledoc """
  One system check at a time on this server (ON6): who asks while one runs waits for it and gets its answer.
  Reloads, tabs and language changes would otherwise queue paid calls without limit. The check runs in a task
  of its own, so it ends even when nobody waits any more. For the same reason, what a caller wants done with
  the answer is done here, whether or not that caller is still there.
  """
  use GenServer

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  The answer of `fun`, or of the run already going on. Exits when that run dies. `done` is called in the
  runner with that answer, or `:failed`, before the caller gets it: it must be quick and must not raise.
  """
  @spec run((-> result), (result | :failed -> term())) :: result when result: term()
  def run(fun, done \\ fn _ -> :ok end) do
    case GenServer.call(__MODULE__, {:run, fun, done}, :infinity) do
      {:ok, result} -> result
      :error -> exit(:check_failed)
    end
  end

  @impl true
  def init(nil), do: {:ok, nil}

  @impl true
  def handle_call({:run, fun, done}, from, nil) do
    %Task{ref: ref} = Task.Supervisor.async_nolink(TejenteWeb.SetupTasks, fun)
    {:noreply, {ref, [{from, done}]}}
  end

  def handle_call({:run, _fun, done}, from, {ref, waiting}),
    do: {:noreply, {ref, [{from, done} | waiting]}}

  @impl true
  def handle_info({ref, result}, {ref, waiting}) do
    Process.demonitor(ref, [:flush])
    answer(waiting, {:ok, result})
  end

  def handle_info({:DOWN, ref, :process, _, _}, {ref, waiting}), do: answer(waiting, :error)

  defp answer(waiting, reply) do
    outcome =
      case reply do
        {:ok, result} -> result
        :error -> :failed
      end

    Enum.each(waiting, fn {from, done} ->
      done.(outcome)
      GenServer.reply(from, reply)
    end)

    {:noreply, nil}
  end
end
