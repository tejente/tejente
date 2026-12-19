defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreatePasswordRecoveryRequests do
  use Ecto.Migration

  # PWR3: who asked for a recovery link, to limit asking (3 per e-mail and 10 per IP and hour). Every
  # request is recorded, with or without account. The IP is kept only as a hash. New table, nothing
  # existing reads it: the rollback is dropping it. The token itself lives in `session_tokens`.
  def change do
    create table(:password_recovery_requests, prefix: "accounts", primary_key: false) do
      add :id, :uuid, primary_key: true
      add :email, :string, null: false
      add :ip_hash, :string
      add :inserted_at, :utc_datetime_usec, null: false
    end

    # the table is created (empty) in this same migration: no lock contention
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:password_recovery_requests, [:email, :inserted_at], prefix: "accounts")
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:password_recovery_requests, [:ip_hash, :inserted_at], prefix: "accounts")
  end
end
