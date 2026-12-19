defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreatePendingTrays do
  use Ecto.Migration

  # The prepared trays of `pending` (ADR-073): three tenant tables under row level security (ADR-031) and a
  # trigger that leaves each domain event in the queue of the trays, in the transaction of the event. New
  # tables holding a derived copy, nothing to backfill and nothing old reads them: expand only.
  @prefix "knowledge"

  def change do
    create table(:pending_trays, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :key_id, :text, null: false, primary_key: true
      add :actor_id, :text, null: false
      add :ready, :boolean, null: false
      add :data, :jsonb, null: false
      add :due_at, :timestamptz
      add :verified_at, :timestamptz
    end

    create table(:pending_items, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :key_id, :text, null: false, primary_key: true
      add :type, :text, null: false, primary_key: true
      add :object_id, :text, null: false, primary_key: true
      add :area, :text
      add :since, :timestamptz
      add :urgency, :text, null: false
      add :expires_at, :timestamptz
      add :mark, :jsonb, null: false
    end

    create table(:pending_changes, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY", primary_key: true
      add :type, :text, null: false
      add :at, :timestamptz, null: false, default: fragment("clock_timestamp()")
    end

    for table <- ~w(pending_trays pending_items pending_changes) do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE knowledge.#{table} ENABLE ROW LEVEL SECURITY", ""
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute "ALTER TABLE knowledge.#{table} FORCE ROW LEVEL SECURITY", ""

      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute """
              CREATE POLICY tenant ON knowledge.#{table}
                USING (network_id = current_setting('app.network_id', true))
                WITH CHECK (network_id = current_setting('app.network_id', true))
              """,
              "DROP POLICY tenant ON knowledge.#{table}"
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE FUNCTION knowledge.queue_pending_change() RETURNS trigger
            LANGUAGE plpgsql
            AS $$ BEGIN
              INSERT INTO knowledge.pending_changes (network_id, type) VALUES (NEW.network_id, NEW.type);
              RETURN NEW;
            END $$
            """,
            "DROP FUNCTION knowledge.queue_pending_change()"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE TRIGGER events_pending AFTER INSERT ON knowledge.events
            FOR EACH ROW EXECUTE FUNCTION knowledge.queue_pending_change()
            """,
            "DROP TRIGGER events_pending ON knowledge.events"
  end
end
