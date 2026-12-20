defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateSkillRefusals do
  use Ecto.Migration

  # SS18 (ADR-085): the agents whose person said no to the network skill, one row per skill and agent. A
  # tenant table under row level security (ADR-031). A table of its own, so no stored struct changes and the
  # previous release reads every row it knew. Expand only.
  @prefix "knowledge"

  def change do
    create table(:skill_refusals, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :skill_id, :text, null: false, primary_key: true
      add :actor, :text, null: false, primary_key: true
      add :key_id, :text, null: false, primary_key: true
      add :core, :integer, null: false
      add :refused_at, :utc_datetime_usec, null: false
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.skill_refusals ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.skill_refusals FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.skill_refusals
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.skill_refusals"
  end
end
