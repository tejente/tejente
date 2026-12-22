defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateSecrets do
  use Ecto.Migration

  # One-time secrets (SPRINT-090, ADR-103): the secrets (encrypted in the browser, emptied when read,
  # cancelled or expired), the PINs of their pickup and the audit that outlives them. Three tenant tables under
  # row level security (ADR-031). New tables only: expand. Rolling back drops them with what they hold.
  @prefix "knowledge"

  def change do
    create table(:secrets, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:seq, :bigserial, null: false)
      add(:owner, :text, null: false)
      add(:owner_user_id, :text, null: false)
      add(:channel, :text, null: false)
      add(:subject, :text, null: false)
      add(:recipient_email, :text, null: true)
      add(:token_hash, :binary, null: true)
      add(:ciphertext, :binary, null: true)
      add(:iv, :binary, null: true)
      add(:state, :text, null: false)
      add(:created_at, :timestamptz, null: false)
      add(:expires_at, :timestamptz, null: false)
      add(:closed_at, :timestamptz, null: true)
    end

    # a secret that is not pending keeps nothing that could read it
    # excellent_migrations:safety-assured-for-next-line check_constraint_added
    create(
      constraint(:secrets, :closed_is_empty,
        prefix: @prefix,
        check: "state = 'pending' OR (ciphertext IS NULL AND iv IS NULL AND token_hash IS NULL)"
      )
    )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:secrets, [:network_id, :token_hash], prefix: @prefix, unique: true))
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:secrets, [:network_id, :owner, :seq], prefix: @prefix))

    create table(:secret_pins, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:secret_id, :text, null: false)
      add(:email, :text, null: false)
      add(:ip_hash, :text, null: true)
      add(:salt, :binary, null: false)
      add(:pin_hash, :binary, null: false)
      add(:attempts, :integer, null: false, default: 0)
      add(:expires_at, :timestamptz, null: false)
      add(:inserted_at, :timestamptz, null: false)
      add(:used_at, :timestamptz, null: true)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:secret_pins, [:network_id, :secret_id], prefix: @prefix))
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:secret_pins, [:network_id, :email, :inserted_at], prefix: @prefix))
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:secret_pins, [:network_id, :ip_hash, :inserted_at], prefix: @prefix))

    create table(:secret_audit, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:seq, :bigserial, null: false)
      add(:secret_id, :text, null: false)
      add(:owner, :text, null: false)
      add(:action, :text, null: false)
      add(:actor, :text, null: true)
      add(:channel, :text, null: false)
      add(:recipient_email, :text, null: true)
      add(:subject, :text, null: false)
      add(:at, :timestamptz, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:secret_audit, [:network_id, :seq], prefix: @prefix))
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:secret_audit, [:network_id, :owner, :seq], prefix: @prefix))
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:secret_audit, [:network_id, :secret_id, :action], prefix: @prefix))

    for table <- ~w(secrets secret_pins secret_audit) do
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
  end
end
