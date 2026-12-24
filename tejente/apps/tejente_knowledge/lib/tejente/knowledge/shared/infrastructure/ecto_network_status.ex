defmodule Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus do
  @moduledoc """
  The projection of a network's status (ADR-031, TN5): one row per network, fed
  by `NetworkStatusSubscriber`. A network with no row is `:active` until told
  otherwise.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.NetworkStatus

  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, Sql}

  @impl true
  def status(scope) do
    case Sql.rows("SELECT status FROM knowledge.network_status WHERE network_id = $1", [
           Sql.network(scope)
         ]) do
      [[status]] -> String.to_existing_atom(status)
      [] -> :active
    end
  end

  @impl true
  def record(scope, status) do
    network = Sql.network(scope)

    {:ok, _} =
      Repo.transaction(fn ->
        if status == :deleted, do: Sql.wait_for_writers!(network)

        Sql.run(
          """
          INSERT INTO knowledge.network_status AS s (network_id, status, updated_at)
          VALUES ($1, $2, now())
          ON CONFLICT (network_id) DO UPDATE SET status = $2, updated_at = now()
          WHERE s.status <> 'deleted'
          """,
          [network, Atom.to_string(status)]
        )
      end)

    :ok
  end

  @impl true
  def active_networks(_scope) do
    "SELECT network_id FROM knowledge.network_status WHERE status = 'active' ORDER BY network_id"
    |> Sql.instance_rows([])
    |> List.flatten()
  end
end
