defmodule Tejente.Accounts.Users.Infrastructure.LoginThrottle do
  @moduledoc """
  The memory of wrong passwords (AUTH18): one process per node, a map from e-mail to the instants of its
  latest failures. Nothing is persisted, so a restart forgets and with several nodes the real limit is a
  multiple of the policy's: a decision of the plan, named there. It stays small: each e-mail keeps only its
  latest 16 failures, and once the map holds 10,000 e-mails those whose last failure is over an hour old go.
  """
  @behaviour Tejente.Accounts.Users.Domain.LoginThrottle
  use GenServer

  @keep 16
  @sweep_over 10_000
  @stale_seconds 3600

  def start_link(_opts), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

  @impl Tejente.Accounts.Users.Domain.LoginThrottle
  def record_failure(key, now), do: GenServer.call(__MODULE__, {:failure, key, now})

  @impl Tejente.Accounts.Users.Domain.LoginThrottle
  def recent_failures(key, since), do: GenServer.call(__MODULE__, {:recent, key, since})

  @impl Tejente.Accounts.Users.Domain.LoginThrottle
  def clear(key), do: GenServer.call(__MODULE__, {:clear, key})

  @impl GenServer
  def init(state), do: {:ok, state}

  @impl GenServer
  def handle_call({:failure, key, now}, _from, state) do
    failures = state |> Map.get(key, []) |> Kernel.++([now]) |> Enum.take(-@keep)
    {:reply, :ok, state |> Map.put(key, failures) |> sweep(now)}
  end

  def handle_call({:recent, key, since}, _from, state) do
    recent = state |> Map.get(key, []) |> Enum.filter(&(DateTime.compare(&1, since) == :gt))
    {:reply, recent, state}
  end

  def handle_call({:clear, key}, _from, state), do: {:reply, :ok, Map.delete(state, key)}

  defp sweep(state, now) when map_size(state) > @sweep_over do
    limit = DateTime.add(now, -@stale_seconds, :second)

    Map.reject(state, fn {_key, failures} ->
      DateTime.compare(List.last(failures), limit) == :lt
    end)
  end

  defp sweep(state, _now), do: state
end
