defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreateUsers do
  use Ecto.Migration

  def change do
    create table(:users, prefix: "accounts", primary_key: false) do
      add :id, :uuid, primary_key: true
      # stored downcased by the Email value object
      add :email, :string, size: 160, null: false
      add :hashed_password, :text, null: false
      add :roles, {:array, :text}, null: false, default: []
      timestamps(type: :utc_datetime_usec)
    end

    # the table is created (empty) in this same migration: no lock contention
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:users, [:email], prefix: "accounts")
  end
end
