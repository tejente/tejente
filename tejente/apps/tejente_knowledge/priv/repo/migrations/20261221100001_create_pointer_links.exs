defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreatePointerLinks do
  use Ecto.Migration

  # Links of claims and entities to pointers (ADR-062): one tenant table under row level security (ADR-031),
  # many to many, with the note of use of each link. New table, nothing to backfill and nothing old reads it:
  # expand only; rolling back drops it with its rows.
  @prefix "knowledge"

  def change do
    create table(:pointer_links, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :pointer_id, :text, null: false, primary_key: true
      add :from_type, :text, null: false, primary_key: true
      add :from_id, :text, null: false, primary_key: true
      add :use_note, :text, null: false
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:pointer_links, [:network_id, :from_type, :from_id],
             prefix: @prefix,
             name: :pointer_links_from
           )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.pointer_links ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.pointer_links FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.pointer_links
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.pointer_links"
  end
end
