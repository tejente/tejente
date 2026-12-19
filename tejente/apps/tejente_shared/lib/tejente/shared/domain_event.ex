defmodule Tejente.Shared.DomainEvent do
  @moduledoc """
  A domain event carries only primitive data. Metadata (event id, occurred_on)
  is added by the event bus in a `Tejente.Shared.EventEnvelope`.
  """
  @doc "Stable, versioned name, e.g. \"<ctx>.<aggregate>.created.v1\"."
  @callback name() :: String.t()
  @callback aggregate_id(event :: struct()) :: String.t()
  @callback to_map(event :: struct()) :: map()
  @callback from_map(map()) :: {:ok, struct()} | {:error, term()}

  defmacro __using__(_opts) do
    quote do
      @behaviour Tejente.Shared.DomainEvent
    end
  end
end
