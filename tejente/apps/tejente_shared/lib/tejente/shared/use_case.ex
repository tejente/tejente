defmodule Tejente.Shared.UseCase do
  @moduledoc """
  Application service contract. `deps` carries the ports (repositories, event
  bus, transaction) so tests can inject in-memory adapters.
  """
  @callback run(input :: map() | struct(), deps :: map()) ::
              :ok | {:ok, term()} | {:error, term()}

  @doc """
  Saves an aggregate and publishes its events atomically:
  `deps.transaction.run(fn -> save; publish end)`.
  """
  @spec commit(map(), struct(), [struct()]) :: :ok | {:ok, term()} | {:error, term()}
  def commit(deps, aggregate, events) do
    deps.transaction.run(fn -> save_and_publish(deps, aggregate, events) end)
  end

  @doc "Saves and publishes; call it when already inside `deps.transaction.run/1`."
  @spec save_and_publish(map(), struct(), [struct()]) :: :ok | {:error, term()}
  def save_and_publish(_deps, _aggregate, []), do: :ok

  def save_and_publish(deps, aggregate, events) do
    with :ok <- deps.repository.save(aggregate), do: deps.event_bus.publish(events)
  end

  defmacro __using__(_opts) do
    quote do
      @behaviour Tejente.Shared.UseCase
    end
  end
end
