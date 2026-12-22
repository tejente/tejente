defmodule Tejente.Knowledge.Shared.Infrastructure.S3Vault.Cleaner do
  @moduledoc """
  Runs `S3Vault.remove_pending/1` every `interval` ms (AD8), started when the vault is on S3. It is not one of
  the processes of the scheduler because those run per active network, and the objects of a deleted network
  must go too. Several nodes may run it at once: each takes rows the others skip, and removing an object twice
  is harmless.
  """
  use GenServer

  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault

  require Logger

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    state = %{
      interval: Keyword.fetch!(opts, :interval),
      run: Keyword.get(opts, :run, &S3Vault.remove_pending/0)
    }

    schedule(state)
    {:ok, state}
  end

  @impl true
  def handle_info(:run, state) do
    try do
      :ok = state.run.()
    catch
      # the term may carry a request with its signature: only its kind is logged
      kind, error ->
        Logger.error("removing the objects of the vault failed: " <> name(kind, error))
    end

    schedule(state)
    {:noreply, state}
  end

  defp name(:error, error), do: inspect(Exception.normalize(:error, error).__struct__)
  defp name(kind, _), do: Atom.to_string(kind)

  defp schedule(%{interval: interval}), do: Process.send_after(self(), :run, interval)
end
