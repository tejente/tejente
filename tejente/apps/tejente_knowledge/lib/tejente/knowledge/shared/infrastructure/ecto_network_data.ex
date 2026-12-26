defmodule Tejente.Knowledge.Shared.Infrastructure.EctoNetworkData do
  @moduledoc "Removes the rows of a network from every tenant table, in one transaction (TN10)."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.NetworkData

  alias Tejente.Knowledge.Shared.Infrastructure.{EctoUnitOfWork, Sql, TenantGuard}
  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault.Records, as: VaultRecords

  @impl true
  def purge(scope) do
    EctoUnitOfWork.whatever_status(scope, fn tx ->
      # the records of files on S3 go by queuing their objects, whatever vault is configured
      :ok = VaultRecords.forget_network(Sql.network(tx))

      for table <- TenantGuard.purged_tables() do
        Sql.run("DELETE FROM knowledge.#{table} WHERE network_id = $1", [Sql.network(tx)])
      end

      :ok
    end)
  end

  @impl true
  def any?(scope) do
    TenantGuard.purged_tables()
    |> Enum.map_join(
      " OR ",
      &"EXISTS (SELECT 1 FROM knowledge.#{&1} WHERE network_id = $1)"
    )
    |> then(&Sql.rows("SELECT #{&1}", [Sql.network(scope)]))
    |> then(&(&1 == [[true]]))
  end
end
