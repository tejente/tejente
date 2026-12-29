defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateWorkClaims do
  use Ecto.Migration

  # PF19, PF20 (SPRINT-157, ADR-146). The claims a work links to, one row each: `data @>` enters no index under
  # row level security. Triggers of `work_items` keep the rows, whatever release writes the work, and mark it
  # `claims_linked`. A work written before them has NULL, the list reads it from `data`, and `QueryColumnsFill`
  # links it. A new tenant table under row level security (ADR-031); the rows go with their work. Expand only.
  @prefix "knowledge"

  def up do
    alter table(:work_items, prefix: @prefix) do
      add :claims_linked, :boolean
    end

    create table(:work_claims, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :claim_id, :text, null: false, primary_key: true

      # the table is new and empty: there is nothing for the reference to validate
      # excellent_migrations:safety-assured-for-next-line column_reference_added
      add :work_id,
          references(:work_items,
            prefix: @prefix,
            column: :id,
            type: :text,
            with: [network_id: :network_id],
            on_delete: :delete_all
          ),
          null: false,
          primary_key: true
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:work_claims, [:network_id, :work_id],
             prefix: @prefix,
             name: :work_claims_work
           )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.work_claims ENABLE ROW LEVEL SECURITY"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.work_claims FORCE ROW LEVEL SECURITY"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE POLICY tenant ON knowledge.work_claims
      USING (network_id = current_setting('app.network_id', true))
      WITH CHECK (network_id = current_setting('app.network_id', true))
    """

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE FUNCTION knowledge.mark_work_claims() RETURNS trigger
    LANGUAGE plpgsql
    AS $$ BEGIN
      NEW.claims_linked := true;
      RETURN NEW;
    END $$
    """

    # The rows of the work follow its links. A save that leaves them as they are writes nothing here.
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE FUNCTION knowledge.link_work_claims() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
    BEGIN
      IF TG_OP = 'UPDATE' THEN
        IF OLD.claims_linked AND OLD.data->'f'->'links' IS NOT DISTINCT FROM NEW.data->'f'->'links' THEN
          RETURN NULL;
        END IF;

        DELETE FROM knowledge.work_claims WHERE network_id = NEW.network_id AND work_id = NEW.id;
      END IF;

      INSERT INTO knowledge.work_claims (network_id, claim_id, work_id)
      SELECT DISTINCT NEW.network_id, link->'$am'->>'id', NEW.id
        FROM jsonb_array_elements(
               CASE WHEN jsonb_typeof(NEW.data->'f'->'links') = 'array' THEN NEW.data->'f'->'links'
                    ELSE '[]'::jsonb END) AS link
       WHERE link->'$am'->'type'->>'$a' = 'claim' AND jsonb_typeof(link->'$am'->'id') = 'string';

      RETURN NULL;
    END
    $$
    """

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE TRIGGER work_items_mark_claims BEFORE INSERT OR UPDATE OF data ON knowledge.work_items
    FOR EACH ROW EXECUTE FUNCTION knowledge.mark_work_claims()
    """

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE TRIGGER work_items_link_claims AFTER INSERT OR UPDATE OF data ON knowledge.work_items
    FOR EACH ROW EXECUTE FUNCTION knowledge.link_work_claims()
    """
  end

  # contract: rolling back the release that reads the links; the one before reads only `data`
  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP TRIGGER work_items_link_claims ON knowledge.work_items"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP TRIGGER work_items_mark_claims ON knowledge.work_items"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP FUNCTION knowledge.link_work_claims()"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP FUNCTION knowledge.mark_work_claims()"
    drop table(:work_claims, prefix: @prefix)

    alter table(:work_items, prefix: @prefix) do
      remove :claims_linked
    end
  end
end
