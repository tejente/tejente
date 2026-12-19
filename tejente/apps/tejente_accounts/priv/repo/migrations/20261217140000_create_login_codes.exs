defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreateLoginCodes do
  use Ecto.Migration

  # CL2-CL4: the six-digit codes to sign in. Every request leaves a row, with or without account (`user_id` is
  # null when there is none and such a code can never be verified), so the limits (3 per e-mail and 10 per IP
  # and hour) count the same everywhere. The code is stored only as a salted PBKDF2 hash; the IP only as a hash.
  # New table, nothing existing reads it: the rollback is dropping it.
  def change do
    create table(:login_codes, prefix: "accounts", primary_key: false) do
      add :id, :uuid, primary_key: true
      add :email, :string, null: false
      add :user_id, :uuid
      add :salt, :binary, null: false
      add :code_hash, :binary, null: false
      add :attempts, :integer, null: false, default: 0
      add :ip_hash, :string
      add :expires_at, :utc_datetime_usec, null: false
      add :used_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
    end

    # the table is created (empty) in this same migration: no lock contention
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:login_codes, [:email, :inserted_at], prefix: "accounts")
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:login_codes, [:ip_hash, :inserted_at], prefix: "accounts")
  end
end
