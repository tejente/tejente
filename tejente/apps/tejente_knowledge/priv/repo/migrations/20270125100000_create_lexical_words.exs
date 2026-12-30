defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateLexicalWords do
  use Ecto.Migration

  # PF42 (SPRINT-175, ADR-147). Under row level security `@@` does not enter the GIN index of the words, and
  # equality of text does enter a btree. So each row of `lexical_index` has here a row for each of its
  # different lexemes, kept by a trigger, whatever release writes. A new tenant table under row level security
  # (ADR-031). Expand only: `lexical_index` keeps its `tsv` and its index, which the release before reads.
  #
  # The table, its indexes and the trigger come first, all at once and on an empty table: from the commit every
  # write keeps its words, and the fill (`LexicalWordsFill`, after this one) only has the rows of before.
  # Creating the trigger waits for the writes under way.
  @prefix "knowledge"

  def up do
    create table(:lexical_words, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false
      add :word, :text, null: false
      add :seq, :bigint, null: false
      add :claim_id, :text, null: false
      add :area, :text
      add :kind, :text
      add :origin, :text, null: false
    end

    # holds what the search filters by and returns, so that it reads only the index
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    ALTER TABLE knowledge.lexical_words ADD CONSTRAINT lexical_words_pkey
      PRIMARY KEY (network_id, word, seq) INCLUDE (claim_id, area, kind, origin)
    """

    # the words of a row, for the trigger and the fill
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:lexical_words, [:network_id, :seq], prefix: @prefix, name: :lexical_words_row)

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.lexical_words ENABLE ROW LEVEL SECURITY"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.lexical_words FORCE ROW LEVEL SECURITY"

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE POLICY tenant ON knowledge.lexical_words
      USING (network_id = current_setting('app.network_id', true))
      WITH CHECK (network_id = current_setting('app.network_id', true))
    """

    # The words are those of `tsv`, not another split of the text. A write that changes nothing held here
    # writes nothing. A change of area only writes them again like any other: updating the column in place,
    # which is in the index, took no less time nor WAL (measured, docs/PERFORMANCE.md).
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE FUNCTION knowledge.write_lexical_words() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
    BEGIN
      IF TG_OP = 'UPDATE' THEN
        IF (OLD.network_id, OLD.seq, COALESCE(OLD.claim_id, OLD.id), OLD.area, OLD.kind,
            COALESCE(OLD.origin, 'text'), tsvector_to_array(OLD.tsv))
           IS NOT DISTINCT FROM
           (NEW.network_id, NEW.seq, COALESCE(NEW.claim_id, NEW.id), NEW.area, NEW.kind,
            COALESCE(NEW.origin, 'text'), tsvector_to_array(NEW.tsv)) THEN
          RETURN NULL;
        END IF;
      END IF;

      IF TG_OP <> 'INSERT' THEN
        DELETE FROM knowledge.lexical_words WHERE network_id = OLD.network_id AND seq = OLD.seq;
      END IF;

      IF TG_OP <> 'DELETE' THEN
        INSERT INTO knowledge.lexical_words (network_id, word, seq, claim_id, area, kind, origin)
        SELECT NEW.network_id, word, NEW.seq, COALESCE(NEW.claim_id, NEW.id), NEW.area, NEW.kind,
               COALESCE(NEW.origin, 'text')
          FROM unnest(tsvector_to_array(NEW.tsv)) AS word;
      END IF;

      RETURN NULL;
    END
    $$
    """

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE TRIGGER lexical_index_words AFTER INSERT OR UPDATE OR DELETE ON knowledge.lexical_index
    FOR EACH ROW EXECUTE FUNCTION knowledge.write_lexical_words()
    """
  end

  # contract: rolling back the release that reads the words; the one before reads only `lexical_index`
  def down do
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP TRIGGER lexical_index_words ON knowledge.lexical_index"
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP FUNCTION knowledge.write_lexical_words()"
    drop table(:lexical_words, prefix: @prefix)
  end
end
