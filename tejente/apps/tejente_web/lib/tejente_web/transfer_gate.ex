defmodule TejenteWeb.TransferGate do
  @moduledoc """
  How many large transfers run at once (CU22, ADR-092): a part, a completion and the download of a file above
  the part size. The limit is `TEJENTE_CUSTODY_CONCURRENT_TRANSFERS`; who finds every place taken is not
  made to wait: it is told it is busy, before anything is read or recorded. A holder that dies gives its place
  back. `exclusive/2` takes a name instead of a place: one completion of an upload at a time.
  """
  use GenServer

  alias TejenteWeb.CustodyLimits

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Runs `fun` in the caller holding a place, or answers `:busy` without running it."
  @spec run((-> result)) :: result | :busy when result: var
  def run(fun) do
    case GenServer.call(__MODULE__, {:acquire, CustodyLimits.concurrent_transfers()}) do
      {:ok, ref} -> hold(ref, fun)
      :busy -> :busy
    end
  end

  @doc "Runs `fun` holding `name`, or answers `:busy` when somebody else holds it."
  @spec exclusive(term(), (-> result)) :: result | :busy when result: var
  def exclusive(name, fun) do
    case GenServer.call(__MODULE__, {:lock, name}) do
      {:ok, ref} -> hold(ref, fun)
      :busy -> :busy
    end
  end

  defp hold(ref, fun) do
    fun.()
  after
    GenServer.cast(__MODULE__, {:release, ref})
  end

  @impl true
  def init(_opts), do: {:ok, %{places: %{}, names: %{}}}

  @impl true
  def handle_call({:acquire, limit}, {pid, _}, state) do
    if map_size(state.places) < limit do
      ref = Process.monitor(pid)
      {:reply, {:ok, ref}, put_in(state.places[ref], true)}
    else
      {:reply, :busy, state}
    end
  end

  def handle_call({:lock, name}, {pid, _}, state) do
    if Map.has_key?(state.names, name) do
      {:reply, :busy, state}
    else
      ref = Process.monitor(pid)
      {:reply, {:ok, ref}, put_in(state.names[name], ref)}
    end
  end

  @impl true
  def handle_cast({:release, ref}, state), do: {:noreply, release(state, ref)}

  @impl true
  def handle_info({:DOWN, ref, :process, _, _}, state), do: {:noreply, release(state, ref)}

  defp release(state, ref) do
    Process.demonitor(ref, [:flush])

    %{
      state
      | places: Map.delete(state.places, ref),
        names: Map.reject(state.names, fn {_, held} -> held == ref end)
    }
  end
end
