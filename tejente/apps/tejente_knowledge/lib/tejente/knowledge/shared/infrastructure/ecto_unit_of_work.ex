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

  @doc "One transaction for what removes a network or its files, which goes on once it is deleted."
  @spec whatever_status(Scope.t(), (Tx.t() -> result)) :: result when result: term()
  def whatever_status(scope, work), do: transaction(scope, [], :any, work)

  defp transaction(%Scope{network_id: network} = scope, areas, mode, work) do
    keys = areas |> Enum.uniq() |> Enum.sort()

    {:ok, result} =
      Repo.transaction(fn ->
        Sql.unit_of_work(network, mode, fn ->
          lock!(network, keys)
          work.(Tx.new(scope, keys))
        end)
      end)

    result
  end

  defp lock!(network, areas) do
    "SELECT DISTINCT hashtextextended($1 || ':' || area, $2) AS key FROM unnest($3::text[]) AS area ORDER BY key"
    |> Sql.rows([network, @lock_seed, areas])
    |> Enum.each(fn [key] -> Repo.query!("SELECT pg_advisory_xact_lock($1::bigint)", [key]) end)
  end
end
