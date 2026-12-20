defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateWorkflows do
  use Ecto.Migration

  # Workflow templates of the areas and their versions (ADR-080): two tenant tables under row level security
  # (ADR-031). The object lives in `data`; the area, state and workflow beside it are what queries filter by.
  # New tables, nothing to backfill and nothing old reads them: expand only; rolling back drops them with
  # their rows.
  @prefix "knowledge"

  def change do
    create table(:workflows, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text, null: false
      add :state, :text, null: false
      add :data, :jsonb, null: false
    end

    # one per area while it is proposed or active, whatever two calls do at once
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:workflows, [:network_id, :area],
             prefix: @prefix,
             where: "state IN ('proposed', 'active')",
             name: :workflows_one_per_area
           )

    create table(:workflow_versions, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :workflow_id, :text, null: false
      add :number, :integer, null: false
      add :area, :text, null: false
      add :state, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:workflow_versions, [:network_id, :workflow_id, :number],
             prefix: @prefix,
             name: :workflow_versions_number
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:workflow_versions, [:network_id, :workflow_id],
             prefix: @prefix,
             where: "state = 'pending'",
             name: :workflow_versions_one_pending
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:workflow_versions, [:network_id, :area, :state],
             prefix: @prefix,
             name: :workflow_versions_area_state
           )

    for table <- ~w(workflows workflow_versions) do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE knowledge.#{table} ENABLE ROW LEVEL SECURITY", ""
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE knowledge.#{table} FORCE ROW LEVEL SECURITY", ""

      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute """
              CREATE POLICY tenant ON knowledge.#{table}
                USING (network_id = current_setting('app.network_id', true))
                WITH CHECK (network_id = current_setting('app.network_id', true))
              """,
              "DROP POLICY tenant ON knowledge.#{table}"
    end
  end
end
