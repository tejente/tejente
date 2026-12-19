defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.NotifyKnowledgeEvents do
  use Ecto.Migration

  # The web refreshes a screen when its network has something new (WB2): every insert in
  # `knowledge.events` notifies the channel `tejente_events` with the network id. Notifications with the
  # same payload inside one transaction are delivered once.
  def up do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE FUNCTION knowledge.notify_event() RETURNS trigger
    LANGUAGE plpgsql
    AS $$ BEGIN PERFORM pg_notify('tejente_events', NEW.network_id); RETURN NEW; END $$
    """

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE TRIGGER events_notify AFTER INSERT ON knowledge.events
    FOR EACH ROW EXECUTE FUNCTION knowledge.notify_event()
    """
  end

  # contract: rolling back the first release of the notification; nothing else reads the channel
  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP TRIGGER events_notify ON knowledge.events"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP FUNCTION knowledge.notify_event()"
  end
end
