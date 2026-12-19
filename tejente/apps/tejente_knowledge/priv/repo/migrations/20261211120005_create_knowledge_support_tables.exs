defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateKnowledgeSupportTables do
  use Ecto.Migration

  # Import jobs, guide examples, usage log and question cache (adapters-pg 002), per network.
  @prefix "knowledge"

  def change do
    create table(:import_jobs, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :status, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:import_jobs, [:network_id, :seq],
             prefix: @prefix,
             name: :import_jobs_runnable,
             where: "status IN ('pending', 'running')"
           )

    create table(:guide_examples, prefix: @prefix, primary_key: false) do
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY", primary_key: true
      add :network_id, :text, null: false
      add :area, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:guide_examples, [:network_id, :area, "seq DESC"],
             prefix: @prefix,
             name: :guide_examples_area
           )

    create table(:usage_log, prefix: @prefix, primary_key: false) do
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY", primary_key: true
      add :network_id, :text, null: false
      add :at, :timestamptz, null: false
      add :areas, {:array, :text}
      add :result_ids, {:array, :text}, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:usage_log, [:network_id, :at], prefix: @prefix, name: :usage_log_at)

    create table(:question_cache, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :claim, :text, null: false, primary_key: true
      add :version, :integer, null: false, primary_key: true
      add :question, :text, null: false
    end
  end
end
