defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateVaultFiles do
  use Ecto.Migration

  # The records of the vault on S3 (SPRINT-087, AD7, AD8, ADR-102): `vault_files`, one row per file with its
  # wrapped key, and `vault_deletions`, the objects with no record that are still to be removed or are being
  # sent. Both tenant tables under row level security (ADR-031). New tables, nothing old reads them: expand
  # only. With the vault on disk they stay empty; rolling back drops them with the keys of the files on S3.
  @prefix "knowledge"

  def change do
    create table(:vault_files, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:ref, :text, null: false, primary_key: true)
      add(:object_key, :text, null: false)
      add(:format, :text, null: true)
      add(:wrapped_key, :binary, null: false)
      add(:size, :bigint, null: false)
      add(:name, :text, null: true)
      add(:media_type, :text, null: true)
      add(:area, :text, null: true)
      add(:visibility, :text, null: true)
      add(:retain_until, :timestamptz, null: true)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:vault_files, [:network_id, :object_key], prefix: @prefix, unique: true))
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:vault_files, [:network_id, :retain_until], prefix: @prefix))

    create table(:vault_deletions, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:object_key, :text, null: false, primary_key: true)
      add(:state, :text, null: false)
      add(:upload_id, :text, null: true)
      add(:not_before, :timestamptz, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:vault_deletions, [:not_before], prefix: @prefix))

    for table <- ~w(vault_files vault_deletions) do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute("ALTER TABLE knowledge.#{table} ENABLE ROW LEVEL SECURITY", "")
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute("ALTER TABLE knowledge.#{table} FORCE ROW LEVEL SECURITY", "")

      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute(
        """
        CREATE POLICY tenant ON knowledge.#{table}
          USING (network_id = current_setting('app.network_id', true))
          WITH CHECK (network_id = current_setting('app.network_id', true))
        """,
        "DROP POLICY tenant ON knowledge.#{table}"
      )
    end

    # the job that removes objects lists the networks that have some, deleted networks too
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      """
      CREATE POLICY instance_deletions ON knowledge.vault_deletions FOR SELECT
        USING (current_setting('app.instance', true) = 'on')
      """,
      "DROP POLICY instance_deletions ON knowledge.vault_deletions"
    )
  end
end
