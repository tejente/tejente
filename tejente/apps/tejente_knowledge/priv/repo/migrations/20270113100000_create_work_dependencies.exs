defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateWorkDependencies do
  use Ecto.Migration

  # What a work waits for (SPRINT-144), apart from the work: an earlier release never reads it. A tenant table
  # under row level security (ADR-031). New table only: expand. Rolling back drops it.
  @prefix "knowledge"

  def change do
    create table(:work_dependencies, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:seq, :bigserial, null: false)
      add(:work_id, :text, null: false)
      add(:depends_on, :text, null: false)
      add(:added_by, :text, null: false)
      add(:added_at, :timestamptz, null: false)
      add(:removed_by, :text)
      add(:removed_at, :timestamptz)
      add(:freed_by, :text)
      add(:stuck_told_at, :timestamptz)
      add(:owes_free, :boolean, null: false, default: false)
      # why it was added and taken off, as who did it wrote it
      add(:added_reason, :text)
      add(:removed_reason, :text)
      # who was already told that this one will not be done
      add(:told_to, {:array, :text}, null: false, default: [])
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:work_dependencies, [:network_id, :work_id], prefix: @prefix))

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:work_dependencies, [:network_id, :depends_on], prefix: @prefix))

    # what the periodic process looks at (WK36)
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(
      index(:work_dependencies, [:network_id, :work_id],
        name: :work_dependencies_to_tell_index,
        where: "owes_free AND (stuck_told_at IS NULL OR removed_at IS NOT NULL)",
        prefix: @prefix
      )
    )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.work_dependencies ENABLE ROW LEVEL SECURITY", "")
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.work_dependencies FORCE ROW LEVEL SECURITY", "")

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      """
      CREATE POLICY tenant ON knowledge.work_dependencies
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """,
      "DROP POLICY tenant ON knowledge.work_dependencies"
    )
  end
end
