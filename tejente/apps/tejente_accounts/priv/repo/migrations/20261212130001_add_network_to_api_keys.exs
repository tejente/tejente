defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.AddNetworkToApiKeys do
  use Ecto.Migration

  # Expand (ADR-034): an API key belongs to one network. Keys created before this
  # migration keep NULL and are refused at the MCP edge until their owner recreates
  # them; no data is invented here.
  def change do
    alter table(:api_keys, prefix: "accounts") do
      add :network_id, :string, size: 80
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:api_keys, [:owner_id, :network_id], prefix: "accounts")
  end
end
