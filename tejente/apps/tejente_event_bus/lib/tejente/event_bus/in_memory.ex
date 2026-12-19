defmodule Tejente.EventBus.InMemory do
  @moduledoc """
  `Tejente.Shared.EventBus` adapter for unit tests. Events are kept in the calling
  process dictionary, so async tests do not interfere with each other.
  """
  @behaviour Tejente.Shared.EventBus

  @key {__MODULE__, :published}

  @impl true
  def publish(events) when is_list(events) do
    Process.put(@key, published() ++ events)
    :ok
  end

  @doc "Events published by the current process, in order."
  @spec published() :: [struct()]
  def published, do: Process.get(@key, [])
end
