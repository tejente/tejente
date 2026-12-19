defmodule Tejente.Knowledge.Infrastructure.PendingTrays.Listener do
  @moduledoc """
  Wakes the process of a network when it has new events (`tejente_events`, the channel of the screens) or a tray
  was asked for (`tejente_pending`), and every `poll_ms` for every active network.
  """
  use GenServer

  require Logger

  alias Tejente.EventBus.DirectConnection
  alias Tejente.Knowledge.Infrastructure.PendingTrays
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoNetworkStatus, Repo}

  @channels ~w(tejente_events tejente_pending)

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    deps =
      case Keyword.get(opts, :deps, {__MODULE__, :no_deps}) do
        {m, f} -> &apply(m, f, [&1])
        fun when is_function(fun, 1) -> fun
      end

    if Keyword.get(opts, :listen, true) do
      # a lost connection ends this process and its supervisor starts it again, which listens anew
      {:ok, notifications} =
        Postgrex.Notifications.start_link(DirectConnection.config(Repo) ++ [name: nil])

      for channel <- @channels, do: Postgrex.Notifications.listen!(notifications, channel)
    end

    # not at once: at boot, what builds the deps (the web) is not up yet
    poll_ms = Keyword.get(opts, :poll_ms, 5_000)
    Process.send_after(self(), :poll, poll_ms)
    {:ok, %{deps: deps, poll_ms: poll_ms}}
  end

  @impl true
  def handle_info({:notification, _pid, _ref, _channel, network}, state) do
    PendingTrays.wake(network, state.deps)
    {:noreply, state}
  end

  def handle_info(:poll, state) do
    for network <- networks(), do: PendingTrays.wake(network, state.deps)
    Process.send_after(self(), :poll, state.poll_ms)
    {:noreply, state}
  end

  def handle_info(_other, state), do: {:noreply, state}

  # A database hiccup must not end the listener: the next poll tries again.
  defp networks do
    EctoNetworkStatus.active_networks(Scope.new("_instance"))
  rescue
    error ->
      Logger.warning("pending trays poll failed: #{Exception.message(error)}")
      []
  end

  @doc false
  def no_deps(network), do: raise("no `deps` configured for the trays (network #{network})")
end
