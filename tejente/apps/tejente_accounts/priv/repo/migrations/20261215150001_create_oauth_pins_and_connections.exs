defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreateOauthPinsAndConnections do
  use Ecto.Migration

  # The e-mail + PIN door of the OAuth server (request 12) and the record of every connection.
  # The PIN is stored salted and hashed, never in clear; the IP only as a hash, for the rate limit.
  def change do
    create table(:oauth_pins, prefix: "accounts", primary_key: false) do
      add :id, :uuid, primary_key: true
      add :email, :string, null: false
      add :user_id, :uuid, null: false
      add :network_id, :string, null: false
      add :client_name, :string, size: 120, null: false
      add :scopes, {:array, :text}, null: false
      add :salt, :binary, null: false
      add :pin_hash, :binary, null: false
      add :attempts, :integer, null: false, default: 0
      add :ip_hash, :string
      add :expires_at, :utc_datetime_usec, null: false
      add :used_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
    end

    # the table is created (empty) in this same migration: no lock contention
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:oauth_pins, [:email, :inserted_at], prefix: "accounts")
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:oauth_pins, [:ip_hash, :inserted_at], prefix: "accounts")

    create table(:oauth_connections, prefix: "accounts", primary_key: false) do
      add :id, :uuid, primary_key: true
      add :user_id, :uuid, null: false
      add :network_id, :string, null: false
      add :client_id, :string, null: false
      add :client_name, :string, size: 120, null: false
      add :scopes, {:array, :text}, null: false
      add :via, :string, null: false, default: "oauth"
      add :last_used_at, :utc_datetime_usec
      add :revoked_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:oauth_connections, [:user_id, :network_id], prefix: "accounts")
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:oauth_connections, [:client_id], prefix: "accounts")
  end
end
