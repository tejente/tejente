defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateSecretRequests do
  use Ecto.Migration

  # Requested secrets (SPRINT-091, ADR-104): a new tenant table under row level security (ADR-031), and three
  # columns of the audit of secrets, null in the lines of the sent ones. Expand only. Rolling back drops them
  # with what they hold.
  @prefix "knowledge"

  def change do
    create table(:secret_requests, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:seq, :bigserial, null: false)
      add(:owner, :text, null: false)
      add(:owner_user_id, :text, null: false)
      add(:channel, :text, null: false)
      add(:subject, :text, null: false)
      add(:recipient_email, :text, null: true)
      add(:pin_required, :boolean, null: false)
      add(:token_hash, :binary, null: true)
      add(:ciphertext, :binary, null: true)
      add(:iv, :binary, null: true)
      add(:state, :text, null: false)
      add(:created_at, :timestamptz, null: false)
      add(:expires_at, :timestamptz, null: false)
      add(:pasted_at, :timestamptz, null: true)
      add(:closed_at, :timestamptz, null: true)
    end

    # only a pasted request holds content, only a waiting one a token: a closed one keeps nothing
    # excellent_migrations:safety-assured-for-next-line check_constraint_added
    create(
      constraint(:secret_requests, :content_only_while_pasted,
        prefix: @prefix,
        check:
          "(state = 'pasted' AND ciphertext IS NOT NULL AND iv IS NOT NULL) OR " <>
            "(state <> 'pasted' AND ciphertext IS NULL AND iv IS NULL)"
      )
    )

    # excellent_migrations:safety-assured-for-next-line check_constraint_added
    create(
      constraint(:secret_requests, :token_only_while_waiting,
        prefix: @prefix,
        check: "state = 'waiting' OR token_hash IS NULL"
      )
    )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:secret_requests, [:network_id, :token_hash], prefix: @prefix, unique: true))
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:secret_requests, [:network_id, :owner, :seq], prefix: @prefix))

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.secret_requests ENABLE ROW LEVEL SECURITY", "")
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute("ALTER TABLE knowledge.secret_requests FORCE ROW LEVEL SECURITY", "")

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      """
      CREATE POLICY tenant ON knowledge.secret_requests
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """,
      "DROP POLICY tenant ON knowledge.secret_requests"
    )

    alter table(:secret_audit, prefix: @prefix) do
      add(:kind, :text, null: true)
      add(:depositor_email, :text, null: true)
      add(:depositor_verified, :boolean, null: true)
    end
  end
end
