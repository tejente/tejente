defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateSearchExtensions do
  use Ecto.Migration

  def up do
    # extensions have no Ecto DSL equivalent
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "CREATE EXTENSION IF NOT EXISTS vector"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "CREATE EXTENSION IF NOT EXISTS unaccent"
  end

  # Extensions are shared by the whole database: never dropped by a rollback.
  def down, do: :ok
end
