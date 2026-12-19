defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateEntities do
  use Ecto.Migration

  # Light entities (ADR-060): two tenant tables under row level security (ADR-031), like work_items and skills.
  # The object lives in `data`; the area, the type and the external identifier beside it are what the queries
  # filter by. New tables, nothing to backfill: expand only.
  @prefix "knowledge"

  def change do
    create table(:entities, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text, null: false
      add :type, :text, null: false
      add :external_id, :text
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:entities, [:network_id, :area, :type],
             prefix: @prefix,
             name: :entities_area_type
           )

    # the external identifier is unique per area and type (EN4): the use case checks it under the area lock, this is the net
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:entities, [:network_id, :area, :type, :external_id],
             prefix: @prefix,
             name: :entities_external_id,
             where: "external_id IS NOT NULL"
           )

    create table(:entity_types, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :area, :text, null: false, primary_key: true
      add :key, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :data, :jsonb, null: false
    end

    for table <- ~w(entities entity_types) do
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
