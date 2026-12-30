defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.LexicalWordsFill do
  use Ecto.Migration

  # PF44 (SPRINT-175, ADR-147): writes the words of the rows written before the trigger. As `QueryColumnsFill`:
  # row level security also holds back the owner of the tables, so the networks are read in one short
  # transaction that lifts it for the owner only, and the rows are then written as each network, in batches
  # with a transaction each. Run again after stopping, it walks the rows again and writes only what is not
  # there.
  #
  # Unlike there, a row without its words is not found by the search. So each batch locks its rows of
  # `lexical_index`: a write of the release before cannot change one between reading it and writing its words,
  # and one that comes after waits, and then removes and writes them with the trigger. And the migration ends
  # by looking for rows without words, and fails if there is one, so the new release does not start.
  @disable_ddl_transaction true
  @disable_migration_lock true

  @batch 500
  @lock_attempts 60
  @lock_pause_ms 2_000

  def up do
    networks = networks()
    Enum.each(networks, &fill(&1, ""))

    # without statistics the planner takes hundreds of times longer to look for the rows without words
    query("ANALYZE knowledge.lexical_words")

    left = Enum.map(networks, &fill_one_by_one/1)

    case Enum.sum(left) do
      0 ->
        # the search reads only the index of the pages vacuum has seen, and plans by what analyze counted
        query("VACUUM (ANALYZE) knowledge.lexical_words")

      rows ->
        raise "#{rows} row(s) of knowledge.lexical_index have no words in knowledge.lexical_words; " <>
                "the migration goes on from here when it is run again"
    end
  end

  # the words are right filled or not, and go with the migration that adds the table
  def down, do: :ok

  # The exclusive lock is asked for a second at a time: while it waits, everybody else waits behind it.
  defp networks(attempts \\ @lock_attempts) do
    {:ok, rows} =
      repo().transaction(
        fn ->
          query("SET LOCAL lock_timeout = '1s'")
          query("ALTER TABLE knowledge.lexical_index NO FORCE ROW LEVEL SECURITY")
          rows = query("SELECT DISTINCT network_id FROM knowledge.lexical_index")
          query("ALTER TABLE knowledge.lexical_index FORCE ROW LEVEL SECURITY")
          rows
        end,
        timeout: :infinity
      )

    List.flatten(rows)
  rescue
    error in Postgrex.Error ->
      if error.postgres[:code] == :lock_not_available and attempts > 1 do
        Process.sleep(@lock_pause_ms)
        networks(attempts - 1)
      else
        reraise error, __STACKTRACE__
      end
  end

  # Walks the ids once, by the primary key: asking each batch which rows have no words made it several times
  # slower. A row somebody is writing is skipped, so no batch waits while it holds rows, and what is skipped or
  # fails is left for `fill_one_by_one/1`.
  defp fill(network, after_id) do
    case ids(network, after_id) do
      [] ->
        :ok

      ids ->
        attempt(network, ids, "SKIP LOCKED")
        fill(network, List.last(ids))
    end
  end

  # what was skipped or failed, a row at a time, waiting for it: one lock at once cannot deadlock. Answers
  # how many are left.
  defp fill_one_by_one(network) do
    case missing(network) do
      [] ->
        0

      ids ->
        Enum.each(ids, &attempt(network, [&1], ""))
        length(missing(network))
    end
  end

  defp ids(network, after_id) do
    sql = """
    SELECT id FROM knowledge.lexical_index WHERE network_id = $1 AND id > $2 ORDER BY id LIMIT $3
    """

    network |> as_network(sql, [network, after_id, @batch]) |> List.flatten()
  end

  # the rows with words to write that have none
  defp missing(network) do
    sql = """
    SELECT l.id FROM knowledge.lexical_index l
     WHERE l.network_id = $1 AND length(l.tsv) > 0 AND NOT EXISTS (
       SELECT 1 FROM knowledge.lexical_words w WHERE w.network_id = l.network_id AND w.seq = l.seq)
     ORDER BY l.id
    """

    network |> as_network(sql, [network]) |> List.flatten()
  end

  # FOR SHARE holds back writes, not reads, and returns the last version of each row. A word the trigger wrote
  # meanwhile is the same one, so it is left.
  defp attempt(network, ids, skip) do
    sql = """
    WITH held AS (
      SELECT network_id, seq, COALESCE(claim_id, id) AS claim_id, area, kind,
             COALESCE(origin, 'text') AS origin, tsv
        FROM knowledge.lexical_index
       WHERE network_id = $1 AND id = ANY($2)
       ORDER BY id FOR SHARE #{skip})
    INSERT INTO knowledge.lexical_words (network_id, word, seq, claim_id, area, kind, origin)
    SELECT network_id, word, seq, claim_id, area, kind, origin
      FROM held CROSS JOIN LATERAL unnest(tsvector_to_array(tsv)) AS word
     ORDER BY word, seq
    ON CONFLICT DO NOTHING
    """

    as_network(network, sql, [network, ids])
    :ok
  rescue
    Postgrex.Error -> :error
  end

  defp as_network(network, sql, params) do
    {:ok, rows} =
      repo().transaction(
        fn ->
          query("SELECT set_config('app.network_id', $1, true)", [network])
          query("SET LOCAL lock_timeout = '5s'")
          query(sql, params)
        end,
        timeout: :infinity
      )

    rows
  end

  defp query(sql, params \\ []),
    do: repo().query!(sql, params, log: false, timeout: :infinity).rows || []
end
