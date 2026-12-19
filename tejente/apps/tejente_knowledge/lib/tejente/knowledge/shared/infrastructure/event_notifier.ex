defmodule Tejente.Knowledge.Shared.Infrastructure.EventNotifier do
  @moduledoc """
  Tells the web that a network has something new (WB2): listens to the PostgreSQL channel
  `tejente_events` (a trigger on `knowledge.events`) and calls `on_event.(network_id)` for each
  notification. One listener per node, so every node refreshes its own LiveViews. A lost
  connection stops the process and its supervisor starts it again (it listens anew).

  `config :tejente_knowledge, #{inspect(__MODULE__)}, on_event: {Module, :function}` (the web names its
  PubSub relay); started by `Tejente.Knowledge.Application` when `start: true`.
  """
  use GenServer

  alias Tejente.EventBus.DirectConnection
  alias Tejente.Knowledge.Shared.Infrastructure.Repo

  @channel "tejente_events"

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: opts[:name])

  @impl true
  def init(opts) do
    # a lost connection ends this process and its supervisor starts it again, which listens anew
    Process.flag(:trap_exit, true)

    {:ok, notifications} =
      Postgrex.Notifications.start_link(DirectConnection.config(Repo) ++ [name: nil])

    {:ok, _ref} = Postgrex.Notifications.listen(notifications, @channel)
    {:ok, %{notifications: notifications, on_event: opts[:on_event] || configured()}}
  end

  @impl true
  def handle_info(
        {:notification, _pid, _ref, @channel, network_id},
        %{on_event: on_event} = state
      ) do
    call(on_event, network_id)
    {:noreply, state}
  end

  def handle_info({:EXIT, notifications, reason}, %{notifications: notifications} = state),
    do: {:stop, {:listener_lost, reason}, state}

  def handle_info(_other, state), do: {:noreply, state}

  defp call({module, function}, network_id), do: apply(module, function, [network_id])
  defp call(fun, network_id) when is_function(fun, 1), do: fun.(network_id)
  defp call(nil, _network_id), do: :ok

  defp configured,
    do: :tejente_knowledge |> Application.get_env(__MODULE__, []) |> Keyword.get(:on_event)
end
