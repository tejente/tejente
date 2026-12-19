defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreateSessionTokens do
  use Ecto.Migration

  def change do
    create table(:session_tokens, prefix: "accounts", primary_key: false) do
      # sha256 of the cookie token: a database leak does not leak sessions
      add :token_hash, :binary, primary_key: true
      # new table: the foreign key is validated on an empty table
      # excellent_migrations:safety-assured-for-next-line column_reference_added
      add :user_id, references(:users, type: :uuid, on_delete: :delete_all, prefix: "accounts"),
        null: false

      add :context, :string, size: 32, null: false
      add :inserted_at, :utc_datetime_usec, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:session_tokens, [:user_id], prefix: "accounts")
  end
end
