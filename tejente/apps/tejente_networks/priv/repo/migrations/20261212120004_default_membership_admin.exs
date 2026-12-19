defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.DefaultMembershipAdmin do
  use Ecto.Migration

  # Expand step 2 of 2: nobody is admin by default; existing members are backfilled to false.
  def up do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE networks.memberships ALTER COLUMN admin SET DEFAULT false"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "UPDATE networks.memberships SET admin = false WHERE admin IS NULL"
  end

  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE networks.memberships ALTER COLUMN admin DROP DEFAULT"
  end
end
