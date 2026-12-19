defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateDocuments do
  use Ecto.Migration

  # Documents in custody (ADR-043): a tenant table under row level security (ADR-031). `tejente_app`
  # gets its grants from the default privileges of the schema.
  @prefix "knowledge"

  def change do
    create table(:documents, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text, null: false
      add :status, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:documents, [:network_id, :area], prefix: @prefix, name: :documents_area)

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.documents ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.documents FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.documents
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.documents"
  end
end
