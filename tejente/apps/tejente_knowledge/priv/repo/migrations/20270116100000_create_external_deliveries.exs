defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateExternalDeliveries do
  use Ecto.Migration

  # What the external systems of a network are told of the cases (SPRINT-149, ADR-142): which systems a
  # version of a workflow tells, kept beside its `data` so that the release before loads it; the queue of the
  # notices, which is also their log, with ids, names of events and results, never a text of a case; and the
  # number that grows within a case. A nullable column and two new tenant tables under row level security
  # (ADR-031): expand. Rolling back drops them with what they hold.
  @prefix "knowledge"

  def change do
    alter table(:workflow_versions, prefix: @prefix) do
      add(:notifies, :jsonb, null: true)
    end

    create table(:external_deliveries, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:seq, :bigserial, null: false)
      add(:system_id, :text, null: false)
      add(:case_id, :text, null: false)
      add(:area, :text, null: false)
      add(:event_id, :text, null: false)
      add(:event, :text, null: false)
      add(:stream, :text, null: false)
      add(:number, :bigint, null: false)
      add(:state, :text, null: false, default: "waiting")
      add(:attempts, :integer, null: false, default: 0)
      add(:result, :text, null: true)
      add(:status, :integer, null: true)
      add(:queued_at, :timestamptz, null: false)
      add(:expires_at, :timestamptz, null: false)
      add(:next_attempt_at, :timestamptz, null: false)
      add(:lease_until, :timestamptz, null: true)
      add(:tried_at, :timestamptz, null: true)
      add(:finished_at, :timestamptz, null: true)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(
      unique_index(:external_deliveries, [:network_id, :system_id, :event_id], prefix: @prefix)
    )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:external_deliveries, [:network_id, :system_id, :seq], prefix: @prefix))

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(
      index(:external_deliveries, [:network_id, :system_id, :next_attempt_at],
        prefix: @prefix,
        where: "state = 'waiting'",
        name: :external_deliveries_waiting_index
      )
    )

    create table(:external_delivery_numbers, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:case_id, :text, null: false, primary_key: true)
      add(:n, :bigint, null: false)
    end

    for table <- ~w(external_deliveries external_delivery_numbers) do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute("ALTER TABLE knowledge.#{table} ENABLE ROW LEVEL SECURITY", "")
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute("ALTER TABLE knowledge.#{table} FORCE ROW LEVEL SECURITY", "")

      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute(
        """
        CREATE POLICY tenant ON knowledge.#{table}
          USING (network_id = current_setting('app.network_id', true))
          WITH CHECK (network_id = current_setting('app.network_id', true))
        """,
        "DROP POLICY tenant ON knowledge.#{table}"
      )
    end
  end
end
