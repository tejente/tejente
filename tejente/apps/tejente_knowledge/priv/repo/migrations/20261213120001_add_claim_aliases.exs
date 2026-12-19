defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddClaimAliases do
  use Ecto.Migration

  # ADR-039: a claim is indexed by its own wording (`origin = 'text'`) and by the phrasings
  # generated for it (`origin = 'alias'`), each row pointing at the claim through `claim_id`;
  # the excerpt of its source is indexed as a lexical alias. The columns are added nullable
  # and backfilled in place (small tables): every writer sets them from now on and readers
  # treat a null as the claim itself / its own text, so the migration needs no rewrite of a
  # constraint. `question_cache` keeps several phrasings per version.
  # contract: rolling back ADR-039 drops the alias columns and the phrasing list; no release
  # from before this one reads them, and the data they hold is regenerable from the claims.
  @prefix "knowledge"

  def up do
    for table <- [:vector_index, :lexical_index] do
      alter table(table, prefix: @prefix) do
        add :claim_id, :text
        add :origin, :text
      end
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "UPDATE knowledge.vector_index SET claim_id = id, origin = 'text'"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "UPDATE knowledge.lexical_index SET claim_id = id, origin = 'text'"

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:vector_index, [:network_id, :claim_id],
             prefix: @prefix,
             name: :vector_index_claim
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:lexical_index, [:network_id, :claim_id],
             prefix: @prefix,
             name: :lexical_index_claim
           )

    alter table(:question_cache, prefix: @prefix) do
      # excellent_migrations:safety-assured-for-next-line json_column_added
      add :questions, :jsonb
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "UPDATE knowledge.question_cache SET questions = jsonb_build_array(question)"
  end

  def down do
    alter table(:question_cache, prefix: @prefix) do
      remove :questions
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    drop index(:lexical_index, [:network_id, :claim_id],
           prefix: @prefix,
           name: :lexical_index_claim
         )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    drop index(:vector_index, [:network_id, :claim_id],
           prefix: @prefix,
           name: :vector_index_claim
         )

    for table <- [:vector_index, :lexical_index] do
      alter table(table, prefix: @prefix) do
        remove :claim_id
        remove :origin
      end
    end
  end
end
