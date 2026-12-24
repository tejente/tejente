defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreateEmailCodes do
  use Ecto.Migration

  # ON38: the six-digit codes that confirm the e-mail of an account that does not exist yet, apart from
  # `login_codes` so that neither serves for the other. The code is stored only as a salted PBKDF2 hash; the
  # IP only as a hash. New table, nothing existing reads it: the rollback is dropping it.
  def change do
    create table(:email_codes, prefix: "accounts", primary_key: false) do
      add :id, :uuid, primary_key: true
      add :email, :string, null: false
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
    create index(:email_codes, [:email, :inserted_at], prefix: "accounts")
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:email_codes, [:ip_hash, :inserted_at], prefix: "accounts")
  end
end
