defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddNetworkImportState do
  use Ecto.Migration

  # SPRINT-181, ADR-158: a network being imported, and an external system that came in with one and waits to be
  # confirmed. Only nullable or defaulted columns: the previous release does not read them. Expand only.
  #
  # The previous release takes the row of `networks` that reserves an id for a deleted network, and writes that
  # here at boot. It never touches `importing_job`, so the trigger keeps a row of an import it would call deleted:
  # it then reads no deleted network and purges nothing. This release clears `importing_job` when it records a
  # delete (`EctoNetworkStatus.record/2`).
  @prefix "knowledge"

  def change do
    alter table(:network_status, prefix: @prefix) do
      add :importing_job, :text, null: true
      add :importing_epoch, :integer, null: true
      add :indexing, :text, null: true
    end

    alter table(:external_systems, prefix: @prefix) do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :waits_confirmation, :boolean, null: false, default: false
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      """
      CREATE FUNCTION knowledge.keep_importing_network() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        RETURN NULL;
      END
      $$
      """,
      "DROP FUNCTION knowledge.keep_importing_network()"
    )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      """
      CREATE TRIGGER keep_importing_network BEFORE UPDATE ON knowledge.network_status FOR EACH ROW
      WHEN (NEW.status = 'deleted' AND OLD.importing_job IS NOT NULL
            AND NEW.importing_job IS NOT DISTINCT FROM OLD.importing_job)
      EXECUTE FUNCTION knowledge.keep_importing_network()
      """,
      "DROP TRIGGER keep_importing_network ON knowledge.network_status"
    )
  end
end
