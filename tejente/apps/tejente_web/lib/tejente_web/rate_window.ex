defmodule TejenteWeb.RateWindow do
  @moduledoc """
  Counts by key in windows of a minute, unless another length is given, in the memory of this server: two servers count apart, and a restart
  starts from zero. For limits that spare the server work, not for what must hold (ADR-143).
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
  def init(:ok) do
    Process.send_after(self(), :forget, @window_ms)
    {:ok, %{}}
  end

  @impl true
  def handle_call({:count, key, window}, _from, seen) do
    now = System.monotonic_time(:millisecond)
    {from, n} = current(seen, key, now)
    {:reply, n + 1, Map.put(seen, key, {from, n + 1, window})}
  end

  def handle_call({:read, key}, _from, seen),
    do: {:reply, elem(current(seen, key, System.monotonic_time(:millisecond)), 1), seen}

  @impl true
  def handle_info(:forget, seen) do
    Process.send_after(self(), :forget, @window_ms)
    now = System.monotonic_time(:millisecond)
    {:noreply, Map.filter(seen, fn {_, {from, _, window}} -> now - from < window end)}
  end

  defp current(seen, key, now) do
    case seen do
      %{^key => {from, n, window}} when now - from < window -> {from, n}
      _ -> {now, 0}
    end
  end
end
