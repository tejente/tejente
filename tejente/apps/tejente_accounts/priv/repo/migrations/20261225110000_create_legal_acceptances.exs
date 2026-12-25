defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreateLegalAcceptances do
  use Ecto.Migration

  # LT11: what each account accepted of the legal texts, and when. Rows are only added and go with the account.
  # New table, nothing existing reads it: the rollback is dropping it.
  def change do
    create table(:legal_acceptances, prefix: "accounts") do
      # a table created here: nothing to lock
      # excellent_migrations:safety-assured-for-next-line column_reference_added
      add :user_id,
          references(:users, type: :uuid, prefix: "accounts", on_delete: :delete_all),
          null: false

      # nil while the default text was in force
      add :number, :integer
      add :hash, :string, null: false
      add :locale, :string, null: false
      add :accepted_at, :utc_datetime_usec, null: false
    end

    # one per publication; NULLs are all different in a unique index, so the default texts have their own, by hash
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:legal_acceptances, [:user_id, :number],
             prefix: "accounts",
             where: "number IS NOT NULL"
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:legal_acceptances, [:user_id, :hash],
             prefix: "accounts",
             where: "number IS NULL"
           )
  end
end
