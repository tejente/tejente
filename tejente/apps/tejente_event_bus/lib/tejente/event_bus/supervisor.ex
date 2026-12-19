defmodule Tejente.EventBus.Supervisor do
  @moduledoc """
  Per-outbox tree: Registry, Notifier (LISTEN), one Consumer per subscriber,
  Reaper and Pruner. With `config :tejente_event_bus, start_consumers: false` (tests)
  nothing is started and delivery happens through `Tejente.EventBus.drain/2`.
  """
  use Supervisor

  def start_link(outbox),
    do: Supervisor.start_link(__MODULE__, outbox, name: Module.concat(outbox, Supervisor))

  @impl true
  def init(outbox) do
    children =
      if Application.get_env(:tejente_event_bus, :start_consumers, true) do
        config = outbox.config()
        registry = registry(outbox)

        consumers =
          for subscriber <- Tejente.EventBus.Config.available_subscribers(config) do
            Supervisor.child_spec({Tejente.EventBus.Consumer, {outbox, subscriber}},
              id: {Tejente.EventBus.Consumer, subscriber}
            )
          end

        [{Registry, keys: :duplicate, name: registry}, {Tejente.EventBus.Notifier, outbox}] ++
          consumers ++ [{Tejente.EventBus.Reaper, outbox}]
      else
        []
      end

    Supervisor.init(children, strategy: :one_for_one)
  end

  def registry(outbox), do: Module.concat(outbox, Registry)
end
