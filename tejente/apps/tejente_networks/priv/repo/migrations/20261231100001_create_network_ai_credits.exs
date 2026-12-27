defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateNetworkAiCredits do
  use Ecto.Migration

  # AIK7: the AI credit of a network, at most one row per network. Expand only: the previous version does not read
  # the table, and a network with no row is what it already is.
  def change do
    create table(:network_ai_credits, primary_key: false, prefix: "networks") do
      add :network_id, :string, primary_key: true
      add :credit_usd, :decimal, precision: 12, scale: 2, null: false
      add :granted_at, :utc_datetime_usec, null: false
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE networks.network_ai_credits ADD CONSTRAINT network_ai_credits_positive CHECK (credit_usd > 0)",
            "ALTER TABLE networks.network_ai_credits DROP CONSTRAINT network_ai_credits_positive"
  end
end
