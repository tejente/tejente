defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.DefaultApiKeyFull do
  use Ecto.Migration

  # AK1. Expand step 2 of 2: a key is not full unless its owner says so.
  def up do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE accounts.api_keys ALTER COLUMN \"full\" SET DEFAULT false"
  end

  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE accounts.api_keys ALTER COLUMN \"full\" DROP DEFAULT"
  end
end
