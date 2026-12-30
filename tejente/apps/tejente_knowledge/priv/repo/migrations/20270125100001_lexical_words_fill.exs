defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.LexicalWordsFill do
  use Ecto.Migration

  # PF44 (SPRINT-175, ADR-147): writes the words of the rows written before the trigger. As `QueryColumnsFill`:
  # row level security also holds back the owner of the tables, so the networks are read in one short
  # transaction that lifts it for the owner only, and the rows are then written as each network, in batches
  # with a transaction each. Run again after stopping, it walks the rows again and writes only what is not
  # there.
  #
  # Unlike there, a row without its words is not found through them. So each batch locks its rows of
  # `lexical_index`: a write of the release before cannot change one between reading it and writing its words,
  # and one that comes after waits, and then removes and writes them with the trigger.
  #
  # A row whose words cannot be written does not stop the migration: with `tejente update` the release before is
  # already stopped, so a failure here leaves the network without service. It is listed in
  # `lexical_words_pending`, which the search reads from `lexical_index`, and a warning says which and why,
  # with the code and message of the error, never its detail, which can carry the values. Only an error of the
  # row is listed; any other, as a lost connection or a missing table, stops the migration.
  @disable_ddl_transaction true
  @disable_migration_lock true

  require Logger

  @batch 500
  @lock_attempts 90
  @lock_pause_ms 1_000
  # The tries of a row held by a write, for all of them together: each waits 1 s for it and 1 s before the
  # next, so they add at most some 30 s to a deploy.
  @held_tries 15
  # how many networks, and rows of each, the warning names
  @named 5
  # the classes of SQLSTATE of an error of the data of a row: data, integrity, rollback of its transaction and
  # a limit of the program, as an entry too large for a btree
  @row_classes ~w(22 23 40 54)

  def up do
    networks = networks()
    Enum.each(networks, &fill(&1, ""))

    # without statistics the planner takes hundreds of times longer to look for the rows without words
    query("ANALYZE knowledge.lexical_words")

    {left, _tries} = Enum.flat_map_reduce(networks, held_tries(), &fill_one_by_one/2)

    # the search reads only the index of the pages vacuum has seen, and plans by what analyze counted
    query("VACUUM (ANALYZE) knowledge.lexical_words")

    if left != [], do: Logger.warning(warning(left))
  end

  # a test lowers it
  defp held_tries,
    do: Application.get_env(:tejente_knowledge, __MODULE__, [])[:held_tries] || @held_tries

  defp warning(left) do
    rows = left |> Enum.map(fn {_network, ids, _error} -> length(ids) end) |> Enum.sum()

    named =
      for {network, ids, error} <- Enum.take(left, @named) do
        "network #{inspect(network)}: #{length(ids)} row(s), ids #{Enum.join(Enum.take(ids, @named), ", ")}; " <>
          "last error #{cause(error)}"
      end

    "#{rows} row(s) of knowledge.lexical_index have no words in knowledge.lexical_words; they are listed in " <>
      "knowledge.lexical_words_pending and the search reads them from lexical_index until a write changes " <>
      "their words, area or kind. " <> Enum.join(named, ". ")
  end

  defp cause(%Postgrex.Error{postgres: %{pg_code: code, message: message}}),
    do: "#{code}: #{message}"

  defp cause(nil), do: "none: held by a write"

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
  # fails is left for `fill_one_by_one/2`.
  defp fill(network, after_id) do
    case ids(network, after_id) do
      [] ->
        :ok

      ids ->
        attempt(network, ids, "SKIP LOCKED")
        fill(network, List.last(ids))
    end
  end

  # What was skipped or failed, a row at a time: one lock at once cannot deadlock. Lists the rows of the
  # network left and answers them, with the last error, and the tries of held rows left.
  defp fill_one_by_one(network, tries) do
    {error, tries} =
      network |> missing() |> Enum.reduce({nil, tries}, &one_by_one(network, &1, &2))

    case list_pending(network) do
      [] -> {[], tries}
      left -> {[{network, left, error}], tries}
    end
  end

  defp one_by_one(network, id, {last, tries}) do
    case attempt_held(network, id, tries) do
      {:ok, tries} -> {last, tries}
      {{:error, error}, tries} -> {of_row!(error), tries}
    end
  end

  # once the tries are spent, a held row is skipped without waiting
  defp attempt_held(network, id, 0), do: {attempt(network, [id], "SKIP LOCKED"), 0}

  defp attempt_held(network, id, tries) do
    case attempt(network, [id], "") do
      {:error, %{postgres: %{code: :lock_not_available}}} when tries > 1 ->
        Process.sleep(@lock_pause_ms)
        attempt_held(network, id, tries - 1)

      {:error, %{postgres: %{code: :lock_not_available}}} = error ->
        {error, 0}

      result ->
        {result, tries}
    end
  end

  defp of_row!(%{postgres: %{code: :lock_not_available}} = error), do: error

  defp of_row!(%{postgres: %{pg_code: <<class::binary-size(2), _::binary>>}} = error)
       when class in @row_classes,
       do: error

  defp of_row!(error), do: raise(error)

  defp ids(network, after_id) do
    sql = """
    SELECT id FROM knowledge.lexical_index WHERE network_id = $1 AND id > $2 ORDER BY id LIMIT $3
    """

    network |> as_network(sql, [network, after_id, @batch]) |> List.flatten()
  end

  # The list of the network is left with its rows that have no words, and no other. It waits for nobody: a
  # write under way of a listed row has taken it out of the list and not committed, so the row is still seen
  # there and is left to that write.
  defp list_pending(network) do
    as_network(
      network,
      """
      WITH done AS (
        SELECT p.id FROM knowledge.lexical_words_pending p WHERE p.network_id = $1 AND NOT EXISTS (
          SELECT 1 FROM knowledge.lexical_index l
           WHERE l.network_id = p.network_id AND l.id = p.id AND length(l.tsv) > 0 AND NOT EXISTS (
             SELECT 1 FROM knowledge.lexical_words w WHERE w.network_id = l.network_id AND w.seq = l.seq))
           FOR UPDATE OF p SKIP LOCKED)
      DELETE FROM knowledge.lexical_words_pending p USING done WHERE p.network_id = $1 AND p.id = done.id
      """,
      [network]
    )

    ids = missing(network)

    as_network(
      network,
      """
      INSERT INTO knowledge.lexical_words_pending (network_id, id)
      SELECT $1, left_id FROM unnest($2::text[]) AS left_id
       WHERE NOT EXISTS (
         SELECT 1 FROM knowledge.lexical_words_pending p WHERE p.network_id = $1 AND p.id = left_id)
      ON CONFLICT DO NOTHING
      """,
      [network, ids]
    )

    ids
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
    error in Postgrex.Error -> {:error, error}
  end

  defp as_network(network, sql, params) do
    {:ok, rows} =
      repo().transaction(
        fn ->
          query("SELECT set_config('app.network_id', $1, true)", [network])
          query("SET LOCAL lock_timeout = '1s'")
          query(sql, params)
        end,
        timeout: :infinity
      )

    rows
  end

  defp query(sql, params \\ []),
    do: repo().query!(sql, params, log: false, timeout: :infinity).rows || []
end
