defmodule Tejente.Knowledge.Shared.Infrastructure.NetworkStatusSubscriber do
  @moduledoc """
  Feeds the local network status projection from the `networks` context's
  events (ADR-031, TN5): created/resumed → active, suspended, deleted.

  The deps of a network are `deps/1` (the Ecto projection); the composition root
  may replace them with `config :tejente_knowledge, __MODULE__, deps: {m, f}`.
  A deleted network is purged (`PurgeNetwork`, TN10; the vault is the configured `:vault`). With none, its
  files stay where they are and a warning says so.
  Idempotent: `RecordNetworkStatus` ignores repeated and late events.
  """
  use Tejente.Shared.EventSubscriber

  require Logger

  alias Tejente.Knowledge.Shared.Application.{PurgeNetwork, RecordNetworkStatus}

  alias Tejente.NetworksContracts.{
    NetworkCreated,
    NetworkDeleted,
    NetworkResumed,
    NetworkSuspended
  }

  @impl true
  def name, do: "knowledge.network_status"

  @impl true
  def subscribed_to, do: [NetworkCreated, NetworkSuspended, NetworkResumed, NetworkDeleted]

  @impl true
  def handle(event), do: handle(event, deps_for(event.network_id))

  @doc "Handles `event` with explicit deps (tests and the composition root)."
  def handle(event, deps) do
    with :ok <- RecordNetworkStatus.run(deps, status(event)), do: purge(event, deps)
  end

  # TN10. Not conditional on the status having just changed: a redelivery after a failed purge
  # finds the status already `:deleted` and must still purge.
  defp purge(%NetworkDeleted{network_id: network}, deps) do
    :ok = PurgeNetwork.run(deps)

    if is_nil(deps.vault),
      do:
        Logger.warning(
          "network #{network} was deleted with no vault configured: its files were not removed"
        )

    :ok
  end

  defp purge(_event, _deps), do: :ok

  defp status(%NetworkCreated{}), do: :active
  defp status(%NetworkResumed{}), do: :active
  defp status(%NetworkSuspended{}), do: :suspended
  defp status(%NetworkDeleted{}), do: :deleted

  @doc """
  The deps this subscriber needs for `network_id`: the scope and the status
  projection on Ecto. `config :tejente_knowledge, __MODULE__, deps: {m, f}` replaces it.
  """
  @spec deps(String.t()) :: Tejente.Knowledge.Shared.Application.Deps.t()
  def deps(network_id) do
    %Tejente.Knowledge.Shared.Application.Deps{
      scope: Tejente.Knowledge.Shared.Domain.Scope.new(network_id),
      network_status: Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus,
      network_data: Tejente.Knowledge.Shared.Infrastructure.EctoNetworkData,
      vault: Application.get_env(:tejente_knowledge, :vault)
    }
  end

  defp deps_for(network_id) do
    case :tejente_knowledge |> Application.get_env(__MODULE__, []) |> Keyword.fetch(:deps) do
      {:ok, {m, f}} -> apply(m, f, [network_id])
      :error -> deps(network_id)
    end
  end
end
