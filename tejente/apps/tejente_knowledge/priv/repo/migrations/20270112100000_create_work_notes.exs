defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateWorkNotes do
  use Ecto.Migration

  # The notes of the works (SPRINT-138), apart from the work: an earlier release never reads them. A tenant
  # table under row level security (ADR-031). New table only: expand. Rolling back drops it.
  @prefix "knowledge"

  def change do
    create table(:work_notes, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:work_id, :text, null: false)
      add(:n, :integer, null: false)
      add(:author, :text, null: false)
      add(:agent, :text)
      add(:text, :text)
      add(:at, :timestamptz, null: false)
      add(:removed_by, :text)
      add(:removed_at, :timestamptz)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(unique_index(:work_notes, [:network_id, :work_id, :n], prefix: @prefix))

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.work_notes ENABLE ROW LEVEL SECURITY", "")
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.work_notes FORCE ROW LEVEL SECURITY", "")

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      """
      CREATE POLICY tenant ON knowledge.work_notes
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """,
      "DROP POLICY tenant ON knowledge.work_notes"
    )
  end
end
