defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateAiUsageLog do
  use Ecto.Migration

  # What every OpenRouter call cost (ADR-048), attributed to a network, a member and,
  # when there is one, an API key. A tenant table under row level security (ADR-031);
  # the instance policy is what lets the superadmin report read every network.
  @prefix "knowledge"

  def change do
    create table(:ai_usage_log, prefix: @prefix, primary_key: false) do
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY", primary_key: true
      add :at, :timestamptz, null: false

      # nil only for instance calls (the embedding probe); a tenant row always carries its network.
      add :network_id, :text
      add :actor_id, :text
      add :api_key_id, :text
      add :api_key_name, :text
      add :kind, :text, null: false
      add :operation, :text, null: false
      add :model, :text, null: false
      add :prompt_tokens, :integer, null: false, default: 0
      add :completion_tokens, :integer, null: false, default: 0
      add :total_tokens, :integer, null: false, default: 0
      add :cached_tokens, :integer, null: false, default: 0
      add :cost, :decimal, precision: 18, scale: 10, null: false, default: 0
      add :cost_source, :text, null: false, default: "none"
      add :is_byok, :boolean, null: false, default: false
      add :latency_ms, :integer
      add :status, :text, null: false
      add :error, :text
      add :openrouter_id, :text
      add :meta, :jsonb, null: false, default: fragment("'{}'::jsonb")
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_usage_log ADD CONSTRAINT ai_usage_log_kind CHECK (kind IN ('chat', 'embedding'))",
            "ALTER TABLE knowledge.ai_usage_log DROP CONSTRAINT ai_usage_log_kind"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_usage_log ADD CONSTRAINT ai_usage_log_cost_source CHECK (cost_source IN ('provider', 'none'))",
            "ALTER TABLE knowledge.ai_usage_log DROP CONSTRAINT ai_usage_log_cost_source"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_usage_log ADD CONSTRAINT ai_usage_log_status CHECK (status IN ('ok', 'error'))",
            "ALTER TABLE knowledge.ai_usage_log DROP CONSTRAINT ai_usage_log_status"

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:ai_usage_log, [:network_id, :at],
             prefix: @prefix,
             name: :ai_usage_log_network_at
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:ai_usage_log, [:at], prefix: @prefix, name: :ai_usage_log_at)

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:ai_usage_log, [:model, :at], prefix: @prefix, name: :ai_usage_log_model_at)

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:ai_usage_log, [:network_id, :actor_id, :at],
             prefix: @prefix,
             name: :ai_usage_log_actor_at
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:ai_usage_log, [:network_id, :api_key_id, :at],
             prefix: @prefix,
             name: :ai_usage_log_key_at
           )

    # ADR-031: a tenant row is visible only inside its network.
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_usage_log ENABLE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.ai_usage_log FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.ai_usage_log
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.ai_usage_log"

    # The instance policy (app.instance = 'on') reads and writes rows without a network:
    # the embedding probe and the superadmin report across networks.
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY instance ON knowledge.ai_usage_log FOR ALL
              USING (current_setting('app.instance', true) = 'on')
              WITH CHECK (current_setting('app.instance', true) = 'on')
            """,
            "DROP POLICY instance ON knowledge.ai_usage_log"
  end
end
