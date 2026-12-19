defmodule Tejente.EventBus.Consumer do
  @moduledoc """
  One process per (outbox, subscriber). Woken by `Tejente.EventBus.Notifier` or by a
  polling timer (fallback for lost notifications and retries whose backoff
  expired). Waits until the subscriber's OTP app is running before consuming,
  so umbrella start order does not matter.
  """
  use GenServer
  require Logger

  alias Tejente.EventBus.Delivery

  def start_link({outbox, subscriber}), do: GenServer.start_link(__MODULE__, {outbox, subscriber})

  @impl true
  def init({outbox, subscriber}) do
    {:ok, _} =
      Registry.register(Tejente.EventBus.Supervisor.registry(outbox), :consumers, subscriber)

    send(self(), :wait_for_app)
    {:ok, %{outbox: outbox, subscriber: subscriber, ready: false, timer: nil}}
  end

  @impl true
  def handle_info(:wait_for_app, state) do
    app = Application.get_application(state.subscriber)

    if app == nil or List.keymember?(Application.started_applications(), app, 0) do
      {:noreply, consume(%{state | ready: true})}
    else
      Process.send_after(self(), :wait_for_app, 200)
      {:noreply, state}
    end
  end

  def handle_info(msg, %{ready: true} = state) when msg in [:wake, :poll],
    do: {:noreply, consume(state)}

  def handle_info(msg, state) when msg in [:wake, :poll], do: {:noreply, state}

  defp consume(state) do
    if state.timer, do: Process.cancel_timer(state.timer)
    config = state.outbox.config()

    try do
      Delivery.drain_subscriber(config, state.subscriber)
    rescue
      exception ->
        Logger.error(
          "event_bus consumer #{state.subscriber.name()}: " <> Exception.message(exception)
        )
    end

    %{state | timer: Process.send_after(self(), :poll, config.poll_interval_ms)}
  end
end
