defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateNetworksSchema do
  use Ecto.Migration

  def change do
    # the context SQL schema has no Ecto DSL equivalent
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "CREATE SCHEMA IF NOT EXISTS networks", "DROP SCHEMA IF EXISTS networks CASCADE"
  end
end
