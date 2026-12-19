defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.EnableKnowledgeRowLevelSecurity do
  use Ecto.Migration

  # ADR-031, third barrier: a row of a tenant table is visible and writable only while
  # `app.network_id` (set per transaction by `Sql` and the unit of work) is its network. With no
  # setting there is no row. FORCE applies the policy to the table owner too.
  @prefix "knowledge"
  @tables ~w(events idempotency claims claim_states gaps disputes subscriptions import_jobs
             guide_examples usage_log question_cache edges vector_index lexical_index
             notice_outbox network_status)

  def up do
    for table <- @tables do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE #{@prefix}.#{table} ENABLE ROW LEVEL SECURITY"
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE #{@prefix}.#{table} FORCE ROW LEVEL SECURITY"

      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute """
      CREATE POLICY tenant ON #{@prefix}.#{table}
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """
    end

    # The one read across networks: which embedding models the instance uses (ADR-019).
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE POLICY instance_models ON #{@prefix}.vector_index FOR SELECT
      USING (current_setting('app.instance', true) = 'on')
    """
  end

  # contract: policies and the row level security flag are only dropped to roll the release back
  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP POLICY instance_models ON #{@prefix}.vector_index"

    for table <- @tables do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "DROP POLICY tenant ON #{@prefix}.#{table}"
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE #{@prefix}.#{table} NO FORCE ROW LEVEL SECURITY"
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE #{@prefix}.#{table} DISABLE ROW LEVEL SECURITY"
    end
  end
end
