defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateKnowledgeSchema do
  use Ecto.Migration

  def change do
    # the context SQL schema has no Ecto DSL equivalent
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "CREATE SCHEMA IF NOT EXISTS knowledge", "DROP SCHEMA IF EXISTS knowledge CASCADE"
  end
end
