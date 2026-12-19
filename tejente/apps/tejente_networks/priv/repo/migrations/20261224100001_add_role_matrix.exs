defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddRoleMatrix do
  use Ecto.Migration

  # Roles with a card and a matrix (RP1-RP4, ADR-065). Expand only: nullable columns (and one with a default,
  # so the running release keeps inserting), three new tables, and the template roles of the networks that
  # exist. What the area configuration grants is not copied: it is read from the area (ADR-065), so nobody who
  # could see or decide changes.
  @prefix "networks"
  @tables ~w(role_area_levels area_visibility role_history)

  def up do
    alter table(:roles, prefix: @prefix) do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :state, :text, null: false, default: "active"
      add :template, :text
      add :archived_at, :timestamptz
      add :area_scope, :text
      add :area_level, :text
    end

    create table(:role_area_levels, prefix: @prefix, primary_key: false) do
      add :network_id, :text, primary_key: true, null: false
      add :role_id, :text, primary_key: true, null: false
      add :area_id, :text, primary_key: true, null: false
      add :level, :text, null: false
    end

    create table(:area_visibility, prefix: @prefix, primary_key: false) do
      add :network_id, :text, primary_key: true, null: false
      add :area_id, :text, primary_key: true, null: false
      add :visibility, :text, null: false
    end

    create table(:role_history, prefix: @prefix, primary_key: false) do
      add :network_id, :text, primary_key: true, null: false
      add :id, :bigserial, primary_key: true
      add :role_id, :text, null: false
      add :actor_id, :text, null: false
      add :action, :text, null: false
      add :reason, :text
      add :changes, :map, null: false
      add :request_id, :text
      add :at, :timestamptz, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:role_history, [:network_id, :request_id],
             prefix: @prefix,
             where: "request_id IS NOT NULL",
             name: :role_history_request_index
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:role_history, [:network_id, :role_id, :id],
             prefix: @prefix,
             name: :role_history_role_index
           )

    # Row level security on the tenant tables. Not forced: this context connects as their owner, so it is the
    # net for any other role that is ever granted access to the schema.
    for table <- @tables do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE #{@prefix}.#{table} ENABLE ROW LEVEL SECURITY"

      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute """
      CREATE POLICY tenant ON #{@prefix}.#{table}
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """
    end

    flush()
    Tejente.Networks.Roles.Infrastructure.TemplateBackfill.run(repo())
  end

  # contract: rolling back drops what this release added; the area configuration still says who sees and decides
  def down do
    for table <- @tables do
      # excellent_migrations:safety-assured-for-next-line table_dropped
      drop table(table, prefix: @prefix)
    end

    alter table(:roles, prefix: @prefix) do
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :state
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :template
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :archived_at
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :area_scope
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :area_level
    end
  end
end
