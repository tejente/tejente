defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateWorkflowMailLog do
  use Ecto.Migration

  # The mails of the workflow subscriptions that went out (SPRINT-126, ADR-125), by person: what the limit of
  # 30 an hour counts. A tenant table under row level security (ADR-031). New table only: expand. Rolling back
  # drops it.
  @prefix "knowledge"

  def change do
    create table(:workflow_mail_log, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:seq, :bigserial, null: false, primary_key: true)
      add(:recipient, :text, null: false)
      add(:sent_at, :timestamptz, null: false)
      add(:over_limit, :boolean, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:workflow_mail_log, [:network_id, :recipient, :sent_at], prefix: @prefix))

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.workflow_mail_log ENABLE ROW LEVEL SECURITY", "")
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.workflow_mail_log FORCE ROW LEVEL SECURITY", "")

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      """
      CREATE POLICY tenant ON knowledge.workflow_mail_log
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """,
      "DROP POLICY tenant ON knowledge.workflow_mail_log"
    )
  end
end
