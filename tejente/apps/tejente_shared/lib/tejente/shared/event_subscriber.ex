defmodule Tejente.Shared.EventSubscriber do
  @moduledoc """
  Reacts to domain events. `name/0` is stored in the database to track
  deliveries, so it must stay stable even if the module is renamed.
  Handlers must be idempotent: delivery is at-least-once.
  """
  @callback name() :: String.t()
  @callback subscribed_to() :: [module()]
  @callback handle(event :: struct()) :: :ok | {:error, term()}

  defmacro __using__(_opts) do
    quote do
      @behaviour Tejente.Shared.EventSubscriber
    end
  end
end
