defmodule Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus do
  @moduledoc """
  The projection of a network's status (ADR-031, TN5): one row per network, fed
  by `NetworkStatusSubscriber`. A network with no row is `:active` until told
  otherwise.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.NetworkStatus

  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, Sql}

  @writers_timeout 120_000

  @impl true
  def status(scope) do
    sql =
      "SELECT status, importing_job IS NOT NULL FROM knowledge.network_status WHERE network_id = $1"

    case Sql.rows(sql, [Sql.network(scope)]) do
      [[status, true]] when status != "deleted" -> :importing
      [[status, _]] -> String.to_existing_atom(status)
      [] -> :active
    end
  end

  @impl true
  def indexing(scope) do
    sql = "SELECT indexing FROM knowledge.network_status WHERE network_id = $1"

    case Sql.rows(sql, [Sql.network(scope)]) do
      [[indexing]] -> indexing
      [] -> nil
    end
  end

  @impl true
  def record(scope, status) do
    network = Sql.network(scope)

    {:ok, _} =
      Repo.transaction(
        fn ->
          # as long as the longest unit of work may take
          if status == :deleted, do: Sql.wait_for_writers!(network, @writers_timeout)

          Sql.run(
            """
            INSERT INTO knowledge.network_status (network_id, status, updated_at)
            VALUES ($1, $2, now())
            ON CONFLICT (network_id) DO UPDATE SET status = $2, updated_at = now(),
              importing_job = CASE WHEN $2 IN ('active', 'deleted') THEN NULL ELSE knowledge.network_status.importing_job END
            """,
            [network, Atom.to_string(status)]
          )
        end,
        timeout: @writers_timeout
      )

    :ok
  end

  @impl true
  def active_networks(_scope) do
    "SELECT network_id FROM knowledge.network_status WHERE status = 'active' ORDER BY network_id"
    |> Sql.instance_rows([])
    |> List.flatten()
  end
end
