defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateNetworkExpiries do
  use Ecto.Migration

  # OR12-OR14: the days a network born from open registration lasts, and the date of each one that has it, with the
  # notices sent for that date. Expand only: 0 days and no row is what the previous version does, which deletes nothing.
  def change do
    alter table(:registration, prefix: "networks") do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :days, :integer, null: false, default: 0
    end

    create table(:network_expiries, primary_key: false, prefix: "networks") do
      add :network_id, :string, primary_key: true
      add :expires_at, :utc_datetime_usec, null: false
      add :set_at, :utc_datetime_usec, null: false
      add :week_notice_at, :utc_datetime_usec
      add :day_notice_at, :utc_datetime_usec
      add :failed_at, :utc_datetime_usec
    end
  end
end
