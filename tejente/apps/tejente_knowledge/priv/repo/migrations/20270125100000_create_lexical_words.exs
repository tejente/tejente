defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateLexicalWords do
  use Ecto.Migration

  # PF42 (SPRINT-175, ADR-147). Under row level security `@@` does not enter the GIN index of the words, and
  # equality of text does enter a btree. So each row of `lexical_index` has here a row for each of its
  # different lexemes, kept by a trigger, whatever release writes. A new tenant table under row level security
  # (ADR-031). Expand only: `lexical_index` keeps its `tsv` and its index, which the release before reads.
  #
  # The table, its indexes and the trigger come first, all at once and on an empty table: from the commit every
  # write keeps its words, and the fill (`LexicalWordsFill`, after this one) only has the rows of before.
  #
  # `lexical_words_pending` lists the rows of `lexical_index` whose words the fill could not write: the search
  # reads those from `lexical_index`. The trigger takes a row out of it when it writes or removes its words.
  # A write under way while the fill lists its row may leave it both written and listed, and one deleted
  # meanwhile may leave its id: the search answers the same with either.
  #
  # Creating the trigger waits for the writes of `lexical_index` under way, and the new ones queue behind it. So
  # it waits 1 s and gives up its turn, and is tried again. Everything here, the tables, their indexes, their
  # security, the function and the trigger, is in one transaction of its own: a try that fails leaves nothing.
  # Out of it is only what Ecto does, noting the version after the commit; `up` finds the table made and does
  # nothing if the process stopped between the two.
  @disable_ddl_transaction true
  @disable_migration_lock true

  @lock_attempts 90
  @lock_pause_ms 1_000

  def up, do: in_one_turn(fn -> unless made?(), do: Enum.each(statements(), &query/1) end)

  # contract: rolling back the release that reads the words; the one before reads only `lexical_index`
  def down do
    in_one_turn(fn ->
      query("DROP TRIGGER IF EXISTS lexical_index_words ON knowledge.lexical_index")
      query("DROP FUNCTION IF EXISTS knowledge.write_lexical_words()")
      query("DROP TABLE IF EXISTS knowledge.lexical_words")
      query("DROP TABLE IF EXISTS knowledge.lexical_words_pending")
    end)
  end

  defp made?, do: query("SELECT to_regclass('knowledge.lexical_words') IS NOT NULL") == [[true]]

  defp in_one_turn(fun, attempts \\ @lock_attempts) do
    repo().transaction(
      fn ->
        query("SET LOCAL lock_timeout = '1s'")
        fun.()
      end,
      timeout: :infinity
    )
  rescue
    error in Postgrex.Error ->
      if error.postgres[:code] == :lock_not_available and attempts > 1 do
        Process.sleep(@lock_pause_ms)
        in_one_turn(fun, attempts - 1)
      else
        reraise error, __STACKTRACE__
      end
  end

  defp query(sql), do: repo().query!(sql, [], timeout: :infinity).rows || []

  defp statements do
    [
      # the primary key holds what the search filters by and returns, so that it reads only the index
      """
      CREATE TABLE knowledge.lexical_words (
        network_id text NOT NULL,
        word text NOT NULL,
        seq bigint NOT NULL,
        claim_id text NOT NULL,
        area text,
        kind text,
        origin text NOT NULL,
        CONSTRAINT lexical_words_pkey
          PRIMARY KEY (network_id, word, seq) INCLUDE (claim_id, area, kind, origin)
      )
      """,
      # the words of a row, for the trigger and the fill
      "CREATE INDEX lexical_words_row ON knowledge.lexical_words (network_id, seq)",
      "ALTER TABLE knowledge.lexical_words ENABLE ROW LEVEL SECURITY",
      "ALTER TABLE knowledge.lexical_words FORCE ROW LEVEL SECURITY",
      """
      CREATE POLICY tenant ON knowledge.lexical_words
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """,
      # no text: the id is enough to read the row, by the primary key of `lexical_index`
      """
      CREATE TABLE knowledge.lexical_words_pending (
        network_id text NOT NULL,
        id text NOT NULL,
        PRIMARY KEY (network_id, id)
      )
      """,
      "ALTER TABLE knowledge.lexical_words_pending ENABLE ROW LEVEL SECURITY",
      "ALTER TABLE knowledge.lexical_words_pending FORCE ROW LEVEL SECURITY",
      """
      CREATE POLICY tenant ON knowledge.lexical_words_pending
        USING (network_id = current_setting('app.network_id', true))
        WITH CHECK (network_id = current_setting('app.network_id', true))
      """,
      # The words are those of `tsv`, not another split of the text. A write that changes nothing held here
      # writes nothing. A change of area only writes them again like any other: updating the column in place,
      # which is in the index, took no less time nor WAL (measured, docs/PERFORMANCE.md).
      """
      CREATE FUNCTION knowledge.write_lexical_words() RETURNS trigger
      LANGUAGE plpgsql
      AS $$
      BEGIN
        IF TG_OP = 'UPDATE' THEN
          IF (OLD.network_id, OLD.id, OLD.seq, COALESCE(OLD.claim_id, OLD.id), OLD.area, OLD.kind,
              COALESCE(OLD.origin, 'text'), tsvector_to_array(OLD.tsv))
             IS NOT DISTINCT FROM
             (NEW.network_id, NEW.id, NEW.seq, COALESCE(NEW.claim_id, NEW.id), NEW.area, NEW.kind,
              COALESCE(NEW.origin, 'text'), tsvector_to_array(NEW.tsv)) THEN
            RETURN NULL;
          END IF;
        END IF;

        IF TG_OP <> 'INSERT' THEN
          DELETE FROM knowledge.lexical_words WHERE network_id = OLD.network_id AND seq = OLD.seq;
          DELETE FROM knowledge.lexical_words_pending WHERE network_id = OLD.network_id AND id = OLD.id;
        END IF;

        IF TG_OP <> 'DELETE' THEN
          INSERT INTO knowledge.lexical_words (network_id, word, seq, claim_id, area, kind, origin)
          SELECT NEW.network_id, word, NEW.seq, COALESCE(NEW.claim_id, NEW.id), NEW.area, NEW.kind,
                 COALESCE(NEW.origin, 'text')
            FROM unnest(tsvector_to_array(NEW.tsv)) AS word;
          DELETE FROM knowledge.lexical_words_pending WHERE network_id = NEW.network_id AND id = NEW.id;
        END IF;

        RETURN NULL;
      END
      $$
      """,
      """
      CREATE TRIGGER lexical_index_words AFTER INSERT OR UPDATE OR DELETE ON knowledge.lexical_index
      FOR EACH ROW EXECUTE FUNCTION knowledge.write_lexical_words()
      """
    ]
  end
end
