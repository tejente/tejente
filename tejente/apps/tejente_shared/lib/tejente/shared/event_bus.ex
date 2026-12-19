defmodule Tejente.Shared.EventBus do
  @moduledoc "Port to publish domain events. Must be called inside `Tejente.Shared.Transaction.run/1`."
  @callback publish(events :: [struct()]) :: :ok | {:error, term()}
end
