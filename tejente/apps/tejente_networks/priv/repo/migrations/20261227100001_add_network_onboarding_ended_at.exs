defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddNetworkOnboardingEndedAt do
  use Ecto.Migration

  # When the onboarding of a network ended (ON19, ON21); null = its administrator has not ended it. Expand
  # only: the previous version neither reads nor writes it. The networks that exist never see the onboarding:
  # they are marked as ended here, in one statement over one row per network.
  def up do
    alter table(:networks, prefix: "networks") do
      add :onboarding_ended_at, :utc_datetime_usec
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "UPDATE networks.networks SET onboarding_ended_at = now()"
  end

  def down do
    alter table(:networks, prefix: "networks") do
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :onboarding_ended_at
    end
  end
end
