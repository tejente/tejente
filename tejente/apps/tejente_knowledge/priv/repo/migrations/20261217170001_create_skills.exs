defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateSkills do
  use Ecto.Migration

  # The skill library (ADR-058): two tenant tables under row level security (ADR-031), like work_items.
  # The object lives in `data`; the area, the name, the skill and the state beside it are what queries
  # filter by. New tables, nothing to backfill: expand only.
  @prefix "knowledge"

  def change do
    create table(:skills, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text, null: false
      add :name, :text, null: false
      add :data, :jsonb, null: false
    end

    # a name is unique in its area (SK1): the use case checks it under the area lock, this is the net
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:skills, [:network_id, :area, :name],
             prefix: @prefix,
             name: :skills_area_name
           )

    create table(:skill_versions, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :skill_id, :text, null: false
      add :area, :text, null: false
      add :state, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:skill_versions, [:network_id, :skill_id],
             prefix: @prefix,
             name: :skill_versions_skill
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:skill_versions, [:network_id, :area, :state],
             prefix: @prefix,
             name: :skill_versions_area_state
           )

    for table <- ~w(skills skill_versions) do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE knowledge.#{table} ENABLE ROW LEVEL SECURITY", ""
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE knowledge.#{table} FORCE ROW LEVEL SECURITY", ""

      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute """
              CREATE POLICY tenant ON knowledge.#{table}
                USING (network_id = current_setting('app.network_id', true))
                WITH CHECK (network_id = current_setting('app.network_id', true))
              """,
              "DROP POLICY tenant ON knowledge.#{table}"
    end
  end
end
