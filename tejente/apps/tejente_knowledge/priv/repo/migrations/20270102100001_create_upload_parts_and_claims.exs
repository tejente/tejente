defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateUploadPartsAndClaims do
  use Ecto.Migration

  # Several servers on one database (SPRINT-088, AD9, CU31, ADR-105): `upload_claims`, who is completing an
  # upload, and, for the vault on S3, `vault_uploads` (one row per upload with parts, and when it was last
  # written) and `vault_parts` (where each part is in the bucket). Tenant tables under row level security
  # (ADR-031). New tables, nothing old reads them: expand only.
  @prefix "knowledge"

  def change do
    create table(:upload_claims, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:upload, :text, null: false, primary_key: true)
      add(:holder, :text, null: false)
      add(:expires_at, :timestamptz, null: false)
    end

    create table(:vault_uploads, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:upload, :text, null: false, primary_key: true)
      add(:document_id, :text, null: true)
      add(:touched_at, :timestamptz, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:vault_uploads, [:network_id, :touched_at], prefix: @prefix))
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:vault_uploads, [:network_id, :document_id], prefix: @prefix))

    create table(:vault_parts, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:upload, :text, null: false, primary_key: true)
      add(:number, :integer, null: false, primary_key: true)
      add(:object_key, :text, null: false)
      add(:salt, :binary, null: false)
      add(:size, :bigint, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:vault_parts, [:network_id, :object_key], prefix: @prefix, unique: true))

    for table <- ~w(upload_claims vault_uploads vault_parts) do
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

    # the job that removes objects looks for parts with no upload, in every network
    for table <- ~w(vault_uploads vault_parts) do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute(
        """
        CREATE POLICY instance_orphans ON knowledge.#{table} FOR SELECT
          USING (current_setting('app.instance', true) = 'on')
        """,
        "DROP POLICY instance_orphans ON knowledge.#{table}"
      )
    end
  end
end
