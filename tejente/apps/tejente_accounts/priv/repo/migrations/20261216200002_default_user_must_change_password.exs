defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.DefaultUserMustChangePassword do
  use Ecto.Migration

  # Expand step 2 of 2: nobody has to change their password unless an admin says so.
  def up do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE accounts.users ALTER COLUMN must_change_password SET DEFAULT false"
  end

  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE accounts.users ALTER COLUMN must_change_password DROP DEFAULT"
  end
end
