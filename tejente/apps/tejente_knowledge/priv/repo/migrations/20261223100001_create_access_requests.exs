defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateAccessRequests do
  use Ecto.Migration

  # Access requests and grants (ADR-069): two tenant tables under row level security (ADR-031). The object
  # lives in `data`; the area, who it is for and the state beside it are what queries filter by. New tables,
  # nothing to backfill and nothing old reads them: expand only; rolling back drops them with their rows.
  @prefix "knowledge"

  def change do
    create table(:access_requests, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text, null: false
      add :requester, :text, null: false
      add :state, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:access_requests, [:network_id, :area, :state],
             prefix: @prefix,
             name: :access_requests_area_state
           )

    # one open request per person and area, whatever two calls do at once
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:access_requests, [:network_id, :requester, :area],
             prefix: @prefix,
             where: "state = 'pending'",
             name: :access_requests_one_open
           )

    create table(:access_grants, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :beneficiary, :text, null: false
      add :state, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:access_grants, [:network_id, :state, :beneficiary],
             prefix: @prefix,
             name: :access_grants_state
           )

    for table <- ~w(access_requests access_grants) do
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
