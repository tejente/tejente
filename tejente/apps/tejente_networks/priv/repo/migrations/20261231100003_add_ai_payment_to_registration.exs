defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddAiPaymentToRegistration do
  use Ecto.Migration

  # OR16: who pays the AI of the networks born from open registration, and the credit of each. Expand only: the
  # previous version neither reads nor writes them, and the defaults cover the row it saves.
  def change do
    alter table(:registration, prefix: "networks") do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :ai_payment, :string, null: false, default: "visitor_key"
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :ai_credit_usd, :decimal, precision: 6, scale: 2, null: false, default: 1.00
    end
  end
end
