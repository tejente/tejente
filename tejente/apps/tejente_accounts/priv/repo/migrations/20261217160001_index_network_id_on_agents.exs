defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.IndexNetworkIdOnAgents do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  # AG1, AG3: the Agentes tab lists the keys and the connections of one network.
  def change do
    create index(:api_keys, [:network_id], prefix: "accounts", concurrently: true)
    create index(:oauth_connections, [:network_id], prefix: "accounts", concurrently: true)
  end
end
