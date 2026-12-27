defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateAiCreditMonths do
  use Ecto.Migration

  # AIK8: what the AI credits spent in each UTC month, for the whole instance. It holds no network and no data of
  # one, so it stays when a network is deleted and only the instance reads and writes it. Expand only.
  @prefix "knowledge"

  def change do
    create table(:ai_credit_months, prefix: @prefix, primary_key: false) do
      add :month, :date, primary_key: true
      add :spent_usd, :decimal, precision: 18, scale: 10, null: false
      add :updated_at, :timestamptz, null: false
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_credit_months ENABLE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_credit_months FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY instance ON knowledge.ai_credit_months FOR ALL
              USING (current_setting('app.instance', true) = 'on')
              WITH CHECK (current_setting('app.instance', true) = 'on')
            """,
            "DROP POLICY instance ON knowledge.ai_credit_months"
  end
end
