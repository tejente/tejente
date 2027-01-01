defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateNetworkExports do
  use Ecto.Migration

  # The exports of a whole network (SPRINT-180, ADR-157): a tenant table under row level security (ADR-031),
  # with no content, only where each stands and what the vault keeps for it. A new table, nothing to backfill
  # and nothing old reads it: expand only; rolling back drops it, and the sealed files it names stay in the
  # vault until their network is deleted.
  @prefix "knowledge"

  def change do
    create table(:network_exports, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :state, :text, null: false
      add :requested_by, :text, null: false
      add :requested_at, :timestamptz, null: false
      add :holder, :text, null: true
      add :lease_until, :timestamptz, null: true
      add :attempts, :integer, null: false, default: 0
      add :progress, :jsonb, null: false
      add :refs, {:array, :text}, null: false, default: []
      add :vault_ref, :text, null: true
      add :size, :bigint, null: true
      add :ready_at, :timestamptz, null: true
      add :expires_at, :timestamptz, null: true
      add :failure, :text, null: true
      add :failure_detail, :text, null: true
    end

    # one is prepared at a time in a network, whatever two calls do at once
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:network_exports, [:network_id],
             prefix: @prefix,
             where: "state = 'preparing'",
             name: :network_exports_one_preparing
           )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.network_exports ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.network_exports FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.network_exports
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.network_exports"

    # the background process looks for what to prepare and to sweep in every network
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY instance_work ON knowledge.network_exports FOR SELECT
              USING (current_setting('app.instance', true) = 'on')
            """,
            "DROP POLICY instance_work ON knowledge.network_exports"
  end
end
