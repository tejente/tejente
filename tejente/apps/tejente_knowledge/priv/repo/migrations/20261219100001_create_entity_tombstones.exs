defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateEntityTombstones do
  use Ecto.Migration

  # What stays of an entity deleted for data protection (SPRINT-023, ADR-060): a record with no data of the
  # entity (id, type, area, who, when, why and counts). A tenant table under row level security (ADR-031).
  # New table, nothing old reads it: expand only; rolling back drops it with its rows.
  @prefix "knowledge"

  def change do
    create table(:entity_tombstones, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:seq, :bigint, generated: "ALWAYS AS IDENTITY")
      add(:area, :text, null: false)
      add(:data, :jsonb, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.entity_tombstones ENABLE ROW LEVEL SECURITY", "")
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.entity_tombstones FORCE ROW LEVEL SECURITY", "")

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      """
      CREATE POLICY tenant ON knowledge.entity_tombstones
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """,
      "DROP POLICY tenant ON knowledge.entity_tombstones"
    )
  end
end
