defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateClaimFragments do
  use Ecto.Migration

  # Which fragments a claim was taken from (request 13, EV5): the way down from a claim to its
  # evidence and the way back, to let the state of a claim decide what its evidence may answer.
  # A tenant table under row level security (ADR-031).
  @prefix "knowledge"

  def change do
    create table(:claim_fragments, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :claim_id, :text, null: false, primary_key: true
      add :fragment_id, :text, null: false, primary_key: true
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:claim_fragments, [:network_id, :fragment_id],
             prefix: @prefix,
             name: :claim_fragments_fragment
           )

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.claim_fragments ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.claim_fragments FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.claim_fragments
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.claim_fragments"
  end
end
