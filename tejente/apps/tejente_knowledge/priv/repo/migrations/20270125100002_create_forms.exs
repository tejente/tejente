defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateForms do
  use Ecto.Migration

  # Forms of an area and their submissions (SPRINT-165, ADR-150): four tenant tables under row level
  # security (ADR-031). The object lives in `data`; what queries filter by is beside it. What somebody sent
  # through a form is only in `content`. New tables, nothing to backfill and nothing old reads them: expand
  # only; rolling back drops them with their rows.
  @prefix "knowledge"

  def change do
    create table(:forms, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text, null: false
      add :state, :text, null: false
      add :data, :jsonb, null: false
    end

    # one per area takes submissions, a paused one keeping the place, whatever two calls do at once
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:forms, [:network_id, :area],
             prefix: @prefix,
             where: "state IN ('published', 'paused')",
             name: :forms_one_published_per_area
           )

    create table(:form_versions, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :form_id, :text, null: false, primary_key: true
      add :number, :integer, null: false, primary_key: true
      add :data, :jsonb, null: false
    end

    create table(:form_submissions, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :form_id, :text, null: false
      add :area, :text, null: false
      add :state, :text, null: false
      add :origin, :text, null: false
      add :submitted_at, :timestamptz, null: false
      add :marked_at, :timestamptz, null: true
      add :data, :jsonb, null: false
      add :content, :jsonb, null: true
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:form_submissions, [:network_id, :form_id, :seq],
             prefix: @prefix,
             name: :form_submissions_by_form
           )

    # what `pending` counts
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:form_submissions, [:network_id, :area, :form_id],
             prefix: @prefix,
             where: "state = 'received'",
             name: :form_submissions_waiting
           )

    # what the purge of spam looks for
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:form_submissions, [:network_id, :marked_at],
             prefix: @prefix,
             where: "state = 'spam' AND content IS NOT NULL",
             name: :form_submissions_spam
           )

    create table(:form_days, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :form_id, :text, null: false, primary_key: true
      add :day, :date, null: false, primary_key: true
      add :sent, :integer, null: false
      add :told_near, :boolean, null: false
      add :told_full, :boolean, null: false
    end

    for table <- ~w(forms form_versions form_submissions form_days) do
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
