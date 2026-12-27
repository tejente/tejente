defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddAiCreditToAiUsageLog do
  use Ecto.Migration

  # AIK9: whether the call was paid with the AI credit of its network. Expand only: the default covers the rows
  # already written and those the previous version still writes, none of which spends a credit.
  def change do
    alter table(:ai_usage_log, prefix: "knowledge") do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :ai_credit, :boolean, null: false, default: false
    end
  end
end
