defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreatePointers do
  use Ecto.Migration

  # Pointers (ADR-061): two tenant tables under row level security (ADR-031), like skills. The object lives in
  # `data`; the area, the state, the destination and the pointer beside it are what queries filter by. New
  # tables, nothing to backfill and nothing old reads them: expand only; rolling back drops them with their rows.
  @prefix "knowledge"

  def change do
    create table(:pointers, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text, null: false
      add :state, :text, null: false
      add :destination, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:pointers, [:network_id, :area, :state],
             prefix: @prefix,
             name: :pointers_area_state
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:pointers, [:network_id, :destination],
             prefix: @prefix,
             name: :pointers_destination
           )

    create table(:pointer_revisions, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :pointer_id, :text, null: false
      add :area, :text, null: false
      add :state, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:pointer_revisions, [:network_id, :pointer_id],
             prefix: @prefix,
             name: :pointer_revisions_pointer
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:pointer_revisions, [:network_id, :area, :state],
             prefix: @prefix,
             name: :pointer_revisions_area_state
           )

    for table <- ~w(pointers pointer_revisions) do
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
