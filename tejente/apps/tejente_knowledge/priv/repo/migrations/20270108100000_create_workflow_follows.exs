defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateWorkflowFollows do
  use Ecto.Migration

  # Workflow subscriptions (SPRINT-125, ADR-125): who follows which workflow, and the queue of their mails.
  # Two tenant tables under row level security (ADR-031). New tables only: expand. Rolling back drops them.
  @prefix "knowledge"

  def change do
    create table(:workflow_follows, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:seq, :bigserial, null: false)
      add(:recipient, :text, null: false)
      add(:workflow_id, :text, null: false)
      add(:area, :text, null: false)
      add(:data, :map, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(
      index(:workflow_follows, [:network_id, :recipient, :workflow_id],
        prefix: @prefix,
        unique: true
      )
    )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:workflow_follows, [:network_id, :area], prefix: @prefix))

    create table(:workflow_mail, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:follow_id, :text, null: false, primary_key: true)
      add(:event_id, :text, null: false, primary_key: true)
      add(:seq, :bigserial, null: false)
      add(:recipient, :text, null: false)
      add(:queued_at, :timestamptz, null: false)
      add(:sent_at, :timestamptz, null: true)
      add(:tried_at, :timestamptz, null: true)
      add(:data, :map, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(
      index(:workflow_mail, [:network_id, :recipient, :seq],
        prefix: @prefix,
        where: "sent_at IS NULL"
      )
    )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:workflow_mail, [:network_id, :queued_at], prefix: @prefix))

    for table <- ~w(workflow_follows workflow_mail) do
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
