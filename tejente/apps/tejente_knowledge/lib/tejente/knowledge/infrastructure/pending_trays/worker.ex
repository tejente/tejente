defmodule Tejente.Knowledge.Infrastructure.PendingTrays.Worker do
  @moduledoc "The process of one network: applies its changes and builds the trays asked for, one run at a time."
  use GenServer, restart: :transient

  require Logger

  alias Tejente.Knowledge.Infrastructure.PendingTrays

  def start_link({network, deps}),
    do: GenServer.start_link(__MODULE__, {network, deps}, name: PendingTrays.name(network))

  @impl true
  def init({network, deps}), do: {:ok, %{network: network, deps: deps}}

  @impl true
  def handle_cast(:wake, state) do
    drop_wakes()

    try do
      case PendingTrays.poll(state.network, state.deps) do
        :idle ->
          :ok

        {:ok, result} ->
          for {key, why} <- result.failed,
              do: Logger.error("pending tray of #{key} in #{state.network}: #{why}")
      end
    rescue
      error ->
        Logger.error(
          "pending trays of #{state.network}: " <>
            Exception.format(:error, error, __STACKTRACE__)
        )
    end

    {:noreply, state}
  end

  # Many writes at once are one run: it reads everything that is waiting.
  defp drop_wakes do
    receive do
      {:"$gen_cast", :wake} -> drop_wakes()
    after
      0 -> :ok
    end
  end
end
