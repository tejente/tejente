defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.AddDomainEventsRetentionIndex do
  use Ecto.Migration
  # concurrent index: no DDL transaction, no migration lock (expand, BUS1)
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change, do: Tejente.EventBus.Migration.add_retention_index(prefix: "accounts")
end
