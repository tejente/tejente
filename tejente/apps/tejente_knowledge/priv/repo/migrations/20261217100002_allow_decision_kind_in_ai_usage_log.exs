defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AllowDecisionKindInAiUsageLog do
  use Ecto.Migration

  # GP12: the answer judge's calls to the decisions endpoint are metered as kind `decision`. The check
  # only widens (old code keeps writing chat and embedding rows, which stay valid). Done in one
  # transaction: no moment without the constraint.
  def up do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_usage_log DROP CONSTRAINT ai_usage_log_kind"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_usage_log ADD CONSTRAINT ai_usage_log_kind CHECK (kind IN ('chat', 'embedding', 'decision')) NOT VALID"
  end

  # contract: rolling back narrows the check again; it needs no `decision` row to exist
  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_usage_log DROP CONSTRAINT ai_usage_log_kind"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_usage_log ADD CONSTRAINT ai_usage_log_kind CHECK (kind IN ('chat', 'embedding')) NOT VALID"
  end
end
