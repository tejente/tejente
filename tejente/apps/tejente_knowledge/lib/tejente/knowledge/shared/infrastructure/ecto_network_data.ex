defmodule Tejente.Knowledge.Shared.Infrastructure.EctoNetworkData do
  @moduledoc "Removes the rows of a network from every tenant table, in one transaction (TN10)."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.NetworkData

  alias Tejente.Knowledge.Shared.Infrastructure.{EctoUnitOfWork, Sql, TenantGuard}

  # The projection of the status stays: a deleted network must keep answering `:not_found`.
  @kept ["network_status"]

  @impl true
  def purge(scope) do
    EctoUnitOfWork.in_areas(scope, [], fn tx ->
      for table <- TenantGuard.tables() -- @kept do
        Sql.run("DELETE FROM knowledge.#{table} WHERE network_id = $1", [Sql.network(tx)])
      end

      :ok
    end)
  end
end
