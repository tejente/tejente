defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddKnowledgeRetentionIndex do
  use Ecto.Migration
  # concurrent index for the outbox retention prune: no DDL transaction, no migration lock
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change, do: Tejente.EventBus.Migration.add_retention_index(prefix: "knowledge")
end
