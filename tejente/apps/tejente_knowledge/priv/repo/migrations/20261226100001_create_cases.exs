defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateCases do
  use Ecto.Migration

  # Cases (ADR-081): a tenant table under row level security (ADR-031), and what links a work to its case as
  # columns of `work_items`, beside `data`, so that an earlier release loads a phase work as a plain one.
  # Expand only: nothing to backfill; rolling back drops the cases and the links.
  @prefix "knowledge"

  def change do
    create table(:cases, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text, null: false
      add :workflow_id, :text, null: false
      add :state, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:cases, [:network_id, :area, :state], prefix: @prefix, name: :cases_area_state)

    alter table(:work_items, prefix: @prefix) do
      add :case_id, :text
      add :phase, :text
      add :visit, :integer
      add :role, :text
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.cases ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.cases FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.cases
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.cases"
  end
end
