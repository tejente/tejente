defmodule TejenteWeb.Mcp.ConfigCache do
  @moduledoc """
  The configuration of a network as the open streams and webhooks of this server read it (MC38, ADR-127):
  what `Composition.load_config/1` answers, kept for a few seconds (`:events_config_ms`, 5 s) and shared by
  all of them. **Never for a request**: a connection, a tool, a poll or the opening of a stream or webhook
  loads it anew, or somebody could follow what they have just lost.

  The age of an entry counts from before its load, so it is never older than it says. A load that fails is
  not kept and an entry past its age is not used, also when the load fails. The process that asks loads, so a
  slow network holds nobody else (two loads at once are accepted); the process of this module only owns the
  table and removes what has grown old.
  """
  use GenServer

  alias TejenteWeb.Composition

  @default_ms 5_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "`Composition.load_config/1`, or what it answered less than the lifetime ago."
  def load_config(network), do: fetch(network, &Composition.load_config/1)

  @doc """
  `Composition.load_config/1` now, whatever is kept, and kept for the next reads: what would end a delivery
  is asked again like this.
  """
  def reload(network), do: keep(network, now(), Composition.load_config(network))

  @doc false
  # `load` answers as `Composition.load_config/1`
  def fetch(network, load) do
    asked = now()

    case :ets.lookup(__MODULE__, network) do
      [{_, loaded, answer}] ->
        if asked - loaded < lifetime(), do: answer, else: keep(network, asked, load.(network))

      [] ->
        keep(network, asked, load.(network))
    end
  end

  defp keep(network, asked, {:ok, _config, _status} = answer) do
    :ets.insert(__MODULE__, {network, asked, answer})
    answer
  end

  defp keep(_network, _asked, failed), do: failed

  defp now, do: System.monotonic_time(:millisecond)

  defp lifetime, do: Application.get_env(:tejente_web, :events_config_ms, @default_ms)

  @impl true
  def init(_opts) do
    :ets.new(__MODULE__, [:named_table, :public, read_concurrency: true])
    schedule()
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    oldest = now() - lifetime()
    :ets.select_delete(__MODULE__, [{{:_, :"$1", :_}, [{:"=<", :"$1", oldest}], [true]}])
    schedule()
    {:noreply, state}
  end

  # no more often than once a second, whatever the lifetime
  defp schedule, do: Process.send_after(self(), :sweep, max(lifetime(), 1_000))
end
