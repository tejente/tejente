defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.DefaultMembershipWakeOnHandoff do
  use Ecto.Migration

  # Expand step 2 of 2: off for everybody.
  def up do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE networks.memberships ALTER COLUMN wake_on_handoff SET DEFAULT false"
  end

  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE networks.memberships ALTER COLUMN wake_on_handoff DROP DEFAULT"
  end
end
