defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreateAccountsSchema do
  use Ecto.Migration

  def change do
    # the context SQL schema has no Ecto DSL equivalent
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "CREATE SCHEMA IF NOT EXISTS accounts", "DROP SCHEMA IF EXISTS accounts CASCADE"
  end
end
