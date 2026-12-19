defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddRoleAssignmentExpiry do
  use Ecto.Migration

  # Role assignments with an optional end date and reason, and their history (SPRINT-030, ADR-066).
  # Expand only: two nullable columns on memberships (a role with no `until` never expires, as before) and one
  # new append-only table with `network_id` first and row level security.
  @prefix "networks"

  def up do
    alter table(:memberships, prefix: @prefix) do
      add :role_until, :map
      add :role_reason, :map
    end

    create table(:role_assignment_history, prefix: @prefix, primary_key: false) do
      add :network_id, :text, primary_key: true, null: false
      add :id, :bigserial, primary_key: true
      add :actor_id, :text, null: false
      add :role_id, :text, null: false
      add :action, :text, null: false
      add :by, :text
      add :reason, :text
      add :until, :timestamptz
      add :request_id, :text
      add :at, :timestamptz, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:role_assignment_history, [:network_id, :request_id],
             prefix: @prefix,
             where: "request_id IS NOT NULL",
             name: :role_assignment_history_request_index
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:role_assignment_history, [:network_id, :actor_id, :id],
             prefix: @prefix,
             name: :role_assignment_history_actor_index
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:role_assignment_history, [:network_id, :role_id, :id],
             prefix: @prefix,
             name: :role_assignment_history_role_index
           )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE #{@prefix}.role_assignment_history ENABLE ROW LEVEL SECURITY"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE POLICY tenant ON #{@prefix}.role_assignment_history
      USING (network_id = current_setting('app.network_id', true))
      WITH CHECK (network_id = current_setting('app.network_id', true))
    """
  end

  # contract: rolling back drops the assignment history and the two new columns; an existing release
  # keeps reading memberships.roles with no end dates.
  def down do
    # excellent_migrations:safety-assured-for-next-line table_dropped
    drop table(:role_assignment_history, prefix: @prefix)

    alter table(:memberships, prefix: @prefix) do
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :role_until
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :role_reason
    end
  end
end
