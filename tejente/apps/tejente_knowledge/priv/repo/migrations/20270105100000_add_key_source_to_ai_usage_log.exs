defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddKeySourceToAiUsageLog do
  use Ecto.Migration

  # AIK5: which OpenRouter key paid the call, the one of the instance or the one of the network. Expand only: the
  # default covers the rows already written and those the previous version still writes.
  def change do
    alter table(:ai_usage_log, prefix: "knowledge") do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :key_source, :text, null: false, default: "instance"
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_usage_log ADD CONSTRAINT ai_usage_log_key_source CHECK (key_source IN ('instance', 'network')) NOT VALID",
            "ALTER TABLE knowledge.ai_usage_log DROP CONSTRAINT ai_usage_log_key_source"
  end
end
