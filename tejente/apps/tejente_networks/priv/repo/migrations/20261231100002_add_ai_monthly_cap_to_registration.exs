defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddAiMonthlyCapToRegistration do
  use Ecto.Migration

  # AIK8: the most the AI credits of the instance may spend in a month, in USD. Expand only: the previous version
  # neither reads nor writes it, and the default covers the row it saves.
  def change do
    alter table(:registration, prefix: "networks") do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :ai_monthly_cap_usd, :decimal, precision: 12, scale: 2, null: false, default: 100.00
    end
  end
end
