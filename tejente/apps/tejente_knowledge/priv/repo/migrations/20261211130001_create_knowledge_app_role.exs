defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateKnowledgeAppRole do
  use Ecto.Migration

  # ADR-031, third barrier. Migrations run as the owner; the core runs its statements as `tejente_app`
  # (`SET ROLE` per transaction, see `Sql`), a role without BYPASSRLS that owns nothing. In
  # production the login role is a member of `tejente_app`; in dev and tests this migration grants it
  # to whoever runs it.
  @prefix "knowledge"

  def up do
    # roles have no Ecto DSL equivalent
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    DO $$
    BEGIN
      IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'tejente_app') THEN
        CREATE ROLE tejente_app NOLOGIN NOSUPERUSER NOBYPASSRLS;
      END IF;
    END
    $$
    """

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "GRANT tejente_app TO CURRENT_USER"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "GRANT USAGE ON SCHEMA #{@prefix} TO tejente_app"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA #{@prefix} TO tejente_app"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA #{@prefix} TO tejente_app"

    # tables and sequences created by later migrations
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    ALTER DEFAULT PRIVILEGES IN SCHEMA #{@prefix}
      GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tejente_app
    """

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER DEFAULT PRIVILEGES IN SCHEMA #{@prefix} GRANT USAGE, SELECT ON SEQUENCES TO tejente_app"
  end

  # Roles are shared by the whole cluster: never dropped by a rollback.
  def down, do: :ok
end
