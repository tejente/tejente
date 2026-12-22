defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddVaultOriginAndShredded do
  use Ecto.Migration

  # The copy of a disk vault to S3 (SPRINT-089, AD10-AD13, ADR-106): `vault_files.origin`, `disk` for a file
  # the copy brought and nothing else has stored since, and `vault_shredded`, the refs shredded with the vault
  # on S3, which the copy does not bring back. A mark is the ref alone: no name, no key, no content. Expand
  # only: a nullable column and a new table that nothing old reads.
  @prefix "knowledge"

  def change do
    alter table(:vault_files, prefix: @prefix) do
      add(:origin, :text, null: true)
    end

    create table(:vault_shredded, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:ref, :text, null: false, primary_key: true)
      add(:shredded_at, :timestamptz, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.vault_shredded ENABLE ROW LEVEL SECURITY", "")
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.vault_shredded FORCE ROW LEVEL SECURITY", "")

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      """
      CREATE POLICY tenant ON knowledge.vault_shredded
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """,
      "DROP POLICY tenant ON knowledge.vault_shredded"
    )
  end
end
