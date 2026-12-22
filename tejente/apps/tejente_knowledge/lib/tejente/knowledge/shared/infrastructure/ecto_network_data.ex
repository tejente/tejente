defmodule Tejente.Knowledge.Shared.Infrastructure.EctoNetworkData do
  @moduledoc "Removes the rows of a network from every tenant table, in one transaction (TN10)."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.NetworkData

  alias Tejente.Knowledge.Shared.Infrastructure.{EctoUnitOfWork, Sql, TenantGuard}
  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault.Records, as: VaultRecords

  # The projection of the status stays: a deleted network must keep answering `:not_found`. The queue of
  # objects to remove from S3 stays until the job removes them.
  @kept ["network_status", "vault_deletions"]

  @impl true
  def purge(scope) do
    EctoUnitOfWork.in_areas(scope, [], fn tx ->
      # the records of files on S3 go by queuing their objects, whatever vault is configured
      :ok = VaultRecords.forget_network(Sql.network(tx))

      for table <- TenantGuard.tables() -- @kept do
        Sql.run("DELETE FROM knowledge.#{table} WHERE network_id = $1", [Sql.network(tx)])
      end

      :ok
    end)
  end
end
