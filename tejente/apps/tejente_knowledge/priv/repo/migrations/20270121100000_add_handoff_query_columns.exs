defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddHandoffQueryColumns do
  use Ecto.Migration

  # PF19, PF20 (SPRINT-157, ADR-146). Under row level security no condition on `data` enters an index, so what
  # the list filters by is also kept in columns. A trigger writes them, whatever release writes the row: also
  # the one before this, which knows only `data`, so a row is never left behind. Rows written before the
  # trigger keep NULL, the list reads them from `data`, and `QueryColumnsFill` fills them.
  # Expand only: nullable columns with no default rewrite nothing.
  @prefix "knowledge"

  def up do
    alter table(:handoffs, prefix: @prefix) do
      add :sender, :text
      add :recipient, :text
      add :expires_at, :timestamptz
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE FUNCTION knowledge.handoff_query_columns() RETURNS trigger
    LANGUAGE plpgsql
    AS $$ BEGIN
      NEW.sender := NEW.data->'f'->>'sender';
      NEW.recipient := NEW.data->'f'->>'to';
      NEW.expires_at := (NEW.data->'f'->'expires_at'->>'$dt')::timestamptz;
      RETURN NEW;
    END $$
    """

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE TRIGGER handoffs_query_columns BEFORE INSERT OR UPDATE OF data ON knowledge.handoffs
    FOR EACH ROW EXECUTE FUNCTION knowledge.handoff_query_columns()
    """
  end

  # contract: rolling back the release that reads the columns; the one before reads only `data`
  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP TRIGGER handoffs_query_columns ON knowledge.handoffs"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP FUNCTION knowledge.handoff_query_columns()"

    alter table(:handoffs, prefix: @prefix) do
      remove :sender
      remove :recipient
      remove :expires_at
    end
  end
end
