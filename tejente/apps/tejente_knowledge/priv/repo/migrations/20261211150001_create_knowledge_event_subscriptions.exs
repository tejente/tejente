defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateKnowledgeEventSubscriptions do
  use Ecto.Migration

  # Webhook subscriptions of MCP events (MC7), kept across restarts. The id is derived from principal,
  # callback URL, event name and arguments, so subscribing again refreshes the same row. The secret
  # is stored encrypted (AES-256-GCM, `Tejente.Knowledge.Infrastructure.EventSubscriptions`).
  @prefix "knowledge"

  def change do
    create table(:event_subscriptions, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :name, :text, null: false
      add :arguments, :jsonb, null: false
      add :url, :text, null: false
      add :secret, :binary, null: false
      add :principal, :text, null: false
      add :member_id, :text, null: false
      add :cursor, :text
      add :refresh_before, :timestamptz
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:event_subscriptions, [:id], prefix: @prefix, name: :event_subscriptions_id)

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE #{@prefix}.event_subscriptions ENABLE ROW LEVEL SECURITY",
            "ALTER TABLE #{@prefix}.event_subscriptions DISABLE ROW LEVEL SECURITY"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE #{@prefix}.event_subscriptions FORCE ROW LEVEL SECURITY",
            "ALTER TABLE #{@prefix}.event_subscriptions NO FORCE ROW LEVEL SECURITY"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON #{@prefix}.event_subscriptions
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON #{@prefix}.event_subscriptions"

    # The delivery of every network is restored at start, before any request names a network.
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY instance_all ON #{@prefix}.event_subscriptions FOR SELECT
              USING (current_setting('app.instance', true) = 'on')
            """,
            "DROP POLICY instance_all ON #{@prefix}.event_subscriptions"
  end
end
