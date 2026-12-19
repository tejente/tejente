defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateWorkItems do
  use Ecto.Migration

  # Work (request 17): a tenant table under row level security (ADR-031), like documents and handoffs.
  # The object lives in `data`; the area and the state beside it are what the queries filter by.
  @prefix "knowledge"

  def change do
    create table(:work_items, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text, null: false
      add :state, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:work_items, [:network_id, :area, :state],
             prefix: @prefix,
             name: :work_items_area_state
           )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.work_items ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.work_items FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.work_items
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.work_items"
  end
end
