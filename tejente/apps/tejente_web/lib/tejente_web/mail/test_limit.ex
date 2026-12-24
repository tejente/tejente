defmodule TejenteWeb.Mail.TestLimit do
  @moduledoc """
  ML4: at most 5 tests of the mail of the instance per account and hour; ML6: at most 10 of the mail of a
  network per network and hour; and of the key of a new network per person and hour (OR3). Kept in memory, as the throttle of
  the sign-in: a restart forgets, and with several servers the limit is one per server.
  """
  use GenServer

  @limit 5
  @window 3600

  def start_link(_opts), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

  @doc """
  Counts one test of `key` at `now` (seconds, monotonic): `:ok`, or `{:error, seconds}` with the wait when it
  is over the limit. A refused one does not count.
  """
  @spec take(String.t(), integer()) :: :ok | {:error, pos_integer()}
  def take(key, now \\ System.monotonic_time(:second), limit \\ @limit),
    do: GenServer.call(__MODULE__, {:take, key, now, limit})

  @impl true
  def init(state), do: {:ok, state}

  @impl true
  def handle_call({:take, key, now, limit}, _from, state) do
    # oldest first; only accounts that may test are ever a key, so the map stays small
    recent = state |> Map.get(key, []) |> Enum.filter(&(&1 > now - @window))

    if length(recent) < limit,
      do: {:reply, :ok, Map.put(state, key, recent ++ [now])},
      else: {:reply, {:error, hd(recent) + @window - now}, Map.put(state, key, recent)}
  end
end
