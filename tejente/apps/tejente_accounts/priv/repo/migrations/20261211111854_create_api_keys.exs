defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreateApiKeys do
  use Ecto.Migration

  def change do
    create table(:api_keys, prefix: "accounts", primary_key: false) do
      add :id, :uuid, primary_key: true
      # new table: the foreign key is validated on an empty table
      # excellent_migrations:safety-assured-for-next-line column_reference_added
      add :owner_id, references(:users, type: :uuid, on_delete: :delete_all, prefix: "accounts"),
        null: false

      add :name, :string, size: 80, null: false
      # public part of the token, used for lookup
      add :prefix, :string, size: 16, null: false
      # sha256 of the secret part; the secret itself is never stored
      add :secret_hash, :binary, null: false
      add :permissions, {:array, :text}, null: false
      add :expires_at, :utc_datetime_usec
      add :revoked_at, :utc_datetime_usec
      add :last_used_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    # the table is created (empty) in this same migration: no lock contention
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:api_keys, [:prefix], prefix: "accounts")
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:api_keys, [:owner_id], prefix: "accounts")
  end
end
