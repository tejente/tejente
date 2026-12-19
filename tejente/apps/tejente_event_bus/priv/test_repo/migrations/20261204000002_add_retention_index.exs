defmodule Tejente.EventBus.TestRepo.Migrations.AddRetentionIndex do
  use Ecto.Migration
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change, do: Tejente.EventBus.Migration.add_retention_index(prefix: "event_bus_test")
end
