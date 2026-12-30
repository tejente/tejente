defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateFormLinks do
  use Ecto.Migration

  # Open links of a form (SPRINT-168, ADR-153): two new tenant tables under row level security (ADR-031) and
  # one nullable column on the submissions, the link each came by. Only the hash of a token is kept. Nothing
  # to backfill and nothing old reads them: expand only; rolling back drops them with their rows.
  @prefix "knowledge"

  def change do
    create table(:form_links, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :form_id, :text, null: false
      add :token_hash, :binary, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:form_links, [:network_id, :token_hash],
             prefix: @prefix,
             name: :form_links_by_token
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:form_links, [:network_id, :form_id, :seq],
             prefix: @prefix,
             name: :form_links_by_form
           )

    create table(:form_link_days, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :link_id, :text, null: false, primary_key: true
      add :day, :date, null: false, primary_key: true
      add :sent, :integer, null: false
      add :told_near, :boolean, null: false
      add :told_full, :boolean, null: false
    end

    alter table(:form_submissions, prefix: @prefix) do
      add :link_id, :text, null: true
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:form_submissions, [:network_id, :form_id, :link_id, :seq],
             prefix: @prefix,
             where: "link_id IS NOT NULL",
             name: :form_submissions_by_link
           )

    for table <- ~w(form_links form_link_days) do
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
