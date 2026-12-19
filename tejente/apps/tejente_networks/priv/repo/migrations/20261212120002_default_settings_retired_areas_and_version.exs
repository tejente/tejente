defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.DefaultSettingsRetiredAreasAndVersion do
  use Ecto.Migration

  # Expand step 2 of 2: defaults for new rows and a backfill of the few existing ones (one row per
  # network). Reversible by dropping the defaults.
  def up do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE networks.settings ALTER COLUMN retired_area_ids SET DEFAULT '{}'"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE networks.settings ALTER COLUMN version SET DEFAULT 0"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "UPDATE networks.settings SET retired_area_ids = '{}' WHERE retired_area_ids IS NULL"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "UPDATE networks.settings SET version = 0 WHERE version IS NULL"
  end

  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE networks.settings ALTER COLUMN retired_area_ids DROP DEFAULT"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE networks.settings ALTER COLUMN version DROP DEFAULT"
  end
end
