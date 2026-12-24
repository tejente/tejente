defmodule Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork do
  @moduledoc """
  One transaction per write with advisory locks on `{network, area}` (ADR-004/005/031). The locks are taken in
  the order of their 64-bit key, so two writers can never wait for each other whatever order they ask in. An
  exception raised by the work rolls everything back and is raised again.

  A deleted network has no unit of work: `:not_found`, also when the delete arrives while the use case runs
  (TN13, ADR-113). The delete waits for the units that are open and then removes what they wrote.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.UnitOfWork

  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, Sql}

  # Keeps area locks apart from other advisory locks in the same database.
  @lock_seed 7421

  @impl true
  def in_area(scope, area, work), do: in_areas(scope, [area], work)

  @impl true
  def in_areas(scope, areas, work), do: transaction(scope, areas, :live, work)

  @doc """
  `in_areas/3` for what removes a network or its files, which goes on once it is deleted, and for who looks at
  the status itself under the lock that keeps the purge of the files away (`S3Vault.Parts`).
  """
  @spec whatever_status(Scope.t(), [String.t()], (Tx.t() -> result)) :: result when result: term()
  def whatever_status(scope, areas \\ [], work), do: transaction(scope, areas, :any, work)

  defp transaction(%Scope{network_id: network} = scope, areas, mode, work) do
    keys = areas |> Enum.uniq() |> Enum.sort()

    {:ok, result} =
      Repo.transaction(fn ->
        Sql.unit_of_work(network, if(mode == :live, do: :locked, else: :any), fn ->
          lock!(network, keys, mode)
          work.(Tx.new(scope, keys))
        end)
      end)

    result
  end

  # The status is read here, with the keys, and not in a statement more of every write: this one runs after the
  # one that took the lock of the network, so it sees the delete it waited for (TN13).
  defp lock!(network, areas, mode) do
    [[deleted?, keys]] =
      Sql.rows(
        """
        SELECT EXISTS (SELECT 1 FROM knowledge.network_status WHERE network_id = $1 AND status = 'deleted'),
               ARRAY(SELECT DISTINCT hashtextextended($1 || ':' || area, $2) AS key
                       FROM unnest($3::text[]) AS area ORDER BY key)
        """,
        [network, @lock_seed, areas]
      )

    if deleted? and mode == :live, do: Sql.not_found!(network)
    Enum.each(keys, &Repo.query!("SELECT pg_advisory_xact_lock($1::bigint)", [&1]))
  end
end
