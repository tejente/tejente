defmodule TejenteWeb.RateWindow do
  @moduledoc """
  Counts by key in windows of a minute, unless another length is given, in the memory of this server: two servers count apart, and a restart
  starts from zero. For limits that spare the server work, not for what must hold (ADR-143). A key is
  forgotten when its window ends, so that nothing of who was counted is kept for longer (FM80).
  """
  use GenServer

  @window_ms 60_000

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Counts one more of `key` and says how many this window has."
  @spec count(term(), pos_integer()) :: pos_integer()
  def count(key, window_ms \\ @window_ms),
    do: GenServer.call(__MODULE__, {:count, key, window_ms})

  @doc "How many of `key` this window has, counting none."
  @spec read(term()) :: non_neg_integer()
  def read(key), do: GenServer.call(__MODULE__, {:read, key})

  @impl true
  def init(:ok), do: {:ok, %{}}

  @impl true
  def handle_call({:count, key, window}, _from, seen) do
    now = System.monotonic_time(:millisecond)
    {from, n} = current(seen, key, now)
    # a window begins: it is dropped when it ends
    if n == 0, do: Process.send_after(self(), {:drop, key, from}, window)
    {:reply, n + 1, Map.put(seen, key, {from, n + 1, window})}
  end

  def handle_call({:read, key}, _from, seen),
    do: {:reply, elem(current(seen, key, System.monotonic_time(:millisecond)), 1), seen}

  # only the window it was set for: a newer one of the same key stays
  @impl true
  def handle_info({:drop, key, from}, seen) do
    case seen do
      %{^key => {^from, _, _}} -> {:noreply, Map.delete(seen, key)}
      _ -> {:noreply, seen}
    end
  end

  defp current(seen, key, now) do
    case seen do
      %{^key => {from, n, window}} when now - from < window -> {from, n}
      _ -> {now, 0}
    end
  end
end
