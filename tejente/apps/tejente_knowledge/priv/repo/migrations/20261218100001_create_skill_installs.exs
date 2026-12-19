defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateSkillInstalls do
  use Ecto.Migration

  # What each agent carries of a skill (ADR-058, cut 2): one row per skill and agent, an agent being the
  # member plus the key it acts through. A tenant table under row level security (ADR-031), like
  # skill_versions. New table, nothing to backfill: expand only.
  @prefix "knowledge"

  def change do
    create table(:skill_installs, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :skill_id, :text, null: false
      add :area, :text, null: false
      add :actor, :text, null: false
      add :key_id, :text, null: false
      add :data, :jsonb, null: false
    end

    # one record per agent and skill: the use case finds it under the area lock, this is the net
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:skill_installs, [:network_id, :skill_id, :actor, :key_id],
             prefix: @prefix,
             name: :skill_installs_agent
           )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.skill_installs ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.skill_installs FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.skill_installs
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.skill_installs"
  end
end
