defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateAiBudgets do
  use Ecto.Migration

  # A network's monthly AI budget (ADR-048): an alert, never a hard limit. One row per
  # network; the instance admin sets it, the network admin only reads it.
  @prefix "knowledge"

  def change do
    create table(:ai_budgets, prefix: @prefix, primary_key: false) do
      add :network_id, :text, primary_key: true
      add :monthly_limit, :decimal, precision: 18, scale: 10, null: false
      add :alert_at, :decimal, precision: 4, scale: 3, null: false, default: 0.8
      add :updated_at, :timestamptz, null: false
      add :updated_by, :text, null: false
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_budgets ADD CONSTRAINT ai_budgets_limit CHECK (monthly_limit > 0)",
            "ALTER TABLE knowledge.ai_budgets DROP CONSTRAINT ai_budgets_limit"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_budgets ADD CONSTRAINT ai_budgets_alert CHECK (alert_at > 0 AND alert_at <= 1)",
            "ALTER TABLE knowledge.ai_budgets DROP CONSTRAINT ai_budgets_alert"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_budgets ENABLE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_budgets FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.ai_budgets
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.ai_budgets"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY instance ON knowledge.ai_budgets FOR ALL
              USING (current_setting('app.instance', true) = 'on')
              WITH CHECK (current_setting('app.instance', true) = 'on')
            """,
            "DROP POLICY instance ON knowledge.ai_budgets"
  end
end
