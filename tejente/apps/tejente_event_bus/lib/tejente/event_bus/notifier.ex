defmodule Tejente.EventBus.Notifier do
  @moduledoc """
  LISTENs on the outbox channel and wakes the consumers on commit. It outlives a Postgres that goes away
  (`DirectConnection.listen/2`); the consumers poll meanwhile.
  """
  use GenServer

  def start_link(outbox),
    do: GenServer.start_link(__MODULE__, outbox, name: Module.concat(outbox, Notifier))

  @impl true
  def init(outbox) do
    config = outbox.config()

    {:ok, pid} =
      Tejente.EventBus.DirectConnection.listen(config.repo, [
        Tejente.EventBus.Config.channel(config)
      ])

    {:ok, %{outbox: outbox, notifications: pid}}
  end

  @impl true
  def handle_info({:notification, _pid, _ref, _channel, _payload}, state) do
    Registry.dispatch(
      Tejente.EventBus.Supervisor.registry(state.outbox),
      :consumers,
      fn entries ->
        for {pid, _} <- entries, do: send(pid, :wake)
      end
    )

    {:noreply, state}
  end
end
