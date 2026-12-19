defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateDocumentFragments do
  use Ecto.Migration

  # The evidence layer (request 13): the literal text of an ingested document, one row per segment of
  # each version. A tenant table under row level security (ADR-031). The vectors of the fragments
  # live in `vector_index` with `kind = 'fragment'`, shared by every version with the same text.
  @prefix "knowledge"

  def change do
    create table(:document_fragments, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :document_id, :text, null: false
      add :version, :integer, null: false
      add :position, :integer, null: false
      add :area, :text, null: false
      add :text, :text, null: false
      add :text_hash, :text, null: false
      add :version_sha256, :text, null: false
      add :vector_id, :text, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:document_fragments, [:network_id, :document_id, :version],
             prefix: @prefix,
             name: :document_fragments_version
           )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.document_fragments ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.document_fragments FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.document_fragments
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.document_fragments"
  end
end
