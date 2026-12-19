defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateAdminLog do
  use Ecto.Migration

  # The admin log of a network (SPRINT-042, ADR-078). Expand only: a new append-only table with `network_id`
  # first and row level security; nothing running reads or writes it.
  @prefix "networks"

  def up do
    create table(:admin_log, prefix: @prefix, primary_key: false) do
      add :network_id, :text, primary_key: true, null: false
      add :id, :bigserial, primary_key: true
      add :at, :timestamptz, null: false
      add :by, :text, null: false
      add :event, :text, null: false
      add :on, :text
      add :reason, :text
      add :detail, :map, null: false, default: %{}
      add :source_id, :text
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:admin_log, [:network_id, :source_id],
             prefix: @prefix,
             where: "source_id IS NOT NULL",
             name: :admin_log_source_index
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:admin_log, [:network_id, :at, :id],
             prefix: @prefix,
             name: :admin_log_at_index
           )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE #{@prefix}.admin_log ENABLE ROW LEVEL SECURITY"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE POLICY tenant ON #{@prefix}.admin_log
      USING (network_id = current_setting('app.network_id', true))
      WITH CHECK (network_id = current_setting('app.network_id', true))
    """
  end

  # contract: rolling back drops the admin log; an existing release does not read it.
  def down do
    # excellent_migrations:safety-assured-for-next-line table_dropped
    drop table(:admin_log, prefix: @prefix)
  end
end
