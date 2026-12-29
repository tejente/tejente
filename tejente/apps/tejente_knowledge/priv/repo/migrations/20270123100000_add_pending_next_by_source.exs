defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddPendingNextBySource do
  use Ecto.Migration

  # PF23, PF26 (SPRINT-159, ADR-148): the next instant of each source of a tray. Its writer changes the column
  # at every write; an update that leaves it as it was comes from who does not know it (the release before this
  # one, or a write that keeps no instants), and empties it, so it is computed again instead of trusted.
  # Expand only: a nullable column with no default rewrites nothing.
  @prefix "knowledge"

  def up do
    alter table(:pending_trays, prefix: @prefix) do
      add :next_by_source, :map
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE FUNCTION knowledge.pending_tray_forget_next() RETURNS trigger
    LANGUAGE plpgsql
    AS $$ BEGIN
      NEW.next_by_source := NULL;
      RETURN NEW;
    END $$
    """

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE TRIGGER pending_trays_forget_next BEFORE UPDATE ON knowledge.pending_trays
    FOR EACH ROW WHEN (NEW.next_by_source IS NOT DISTINCT FROM OLD.next_by_source)
    EXECUTE FUNCTION knowledge.pending_tray_forget_next()
    """
  end

  # contract: rolling back the release that reads the column; the one before never reads it
  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP TRIGGER pending_trays_forget_next ON knowledge.pending_trays"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP FUNCTION knowledge.pending_tray_forget_next()"

    alter table(:pending_trays, prefix: @prefix) do
      remove :next_by_source
    end
  end
end
