defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateStorageLedger do
  use Ecto.Migration

  # What the files of a network with a limit take (OR10, ADR-121): a row per content of the vault and per part of an
  # upload. Tenant table under row level security (ADR-031). New table, nothing old reads it: expand only.
  def change do
    create table(:storage_ledger, prefix: "knowledge", primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:key, :text, null: false, primary_key: true)
      add(:bytes, :bigint, null: false)
      add(:upload, :text, null: true)
      add(:part, :boolean, null: false)
      add(:kept, :boolean, null: false)
      add(:at, :timestamptz, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:storage_ledger, [:network_id, :upload], prefix: "knowledge"))

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.storage_ledger ENABLE ROW LEVEL SECURITY", "")
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.storage_ledger FORCE ROW LEVEL SECURITY", "")

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      """
      CREATE POLICY tenant ON knowledge.storage_ledger
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """,
      "DROP POLICY tenant ON knowledge.storage_ledger"
    )
  end
end
