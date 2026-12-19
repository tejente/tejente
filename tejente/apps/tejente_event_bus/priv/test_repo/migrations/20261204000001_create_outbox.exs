defmodule Tejente.EventBus.TestRepo.Migrations.CreateOutbox do
  use Ecto.Migration

  def change do
    execute "CREATE SCHEMA IF NOT EXISTS event_bus_test",
            "DROP SCHEMA IF EXISTS event_bus_test CASCADE"

    Tejente.EventBus.Migration.change(prefix: "event_bus_test")
  end
end
