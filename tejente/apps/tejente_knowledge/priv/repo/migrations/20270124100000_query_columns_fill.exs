defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.QueryColumnsFill do
  use Ecto.Migration

  require Logger

  # PF21 (SPRINT-157, ADR-146): fills the handoffs and works written before the triggers. Writing `data` again
  # fires them. Row level security also holds back the owner of the tables, and nothing in this schema lists
  # the networks: they are read in one short transaction that lifts it for the owner only, and that nobody else
  # sees. The rows are then written as each network, in batches with a transaction each, so no lock is held for
  # long and a stopped migration goes on where it was.
  # A row that cannot be filled never stops a deploy: the lists read it from `data`.
  @disable_ddl_transaction true
  @disable_migration_lock true

  @batch 500
  @lock_attempts 60
  @lock_pause_ms 2_000

  # table => what an unfilled row looks like
  @tables [{"handoffs", "expires_at IS NULL"}, {"work_items", "claims_linked IS NULL"}]

  def up do
    for {table, unfilled} <- @tables do
      left =
        for network <- networks(table, unfilled) do
          fill(network, table, unfilled, "")
          fill_one_by_one(network, table, unfilled)
        end

      warn(table, Enum.sum(left))
    end
  end

  # the rows are right filled or not, and the columns go with the migrations that add them
  def down, do: :ok

  # The exclusive lock is asked for a second at a time: while it waits, everybody else waits behind it. After
  # some three minutes the migration fails, and the next start goes on from here.
  defp networks(table, unfilled, attempts \\ @lock_attempts) do
    {:ok, rows} =
      repo().transaction(
        fn ->
          query("SET LOCAL lock_timeout = '1s'")
          query("ALTER TABLE knowledge.#{table} NO FORCE ROW LEVEL SECURITY")

          rows = query("SELECT DISTINCT network_id FROM knowledge.#{table} WHERE #{unfilled}")
          query("ALTER TABLE knowledge.#{table} FORCE ROW LEVEL SECURITY")
          rows
        end,
        timeout: :infinity
      )

    List.flatten(rows)
  rescue
    error in Postgrex.Error ->
      if error.postgres[:code] == :lock_not_available and attempts > 1 do
        Process.sleep(@lock_pause_ms)
        networks(table, unfilled, attempts - 1)
      else
        reraise error, __STACKTRACE__
      end
  end

  # Walks the ids once. A row somebody is writing is skipped (the trigger fills it), and a batch that fails is
  # left for `fill_one_by_one/3`.
  defp fill(network, table, unfilled, after_id) do
    case unfilled_ids(network, table, unfilled, after_id, @batch) do
      [] ->
        :ok

      ids ->
        attempt(
          network,
          """
          UPDATE knowledge.#{table} SET data = data
           WHERE network_id = $1 AND id IN (
             SELECT id FROM knowledge.#{table}
              WHERE network_id = $1 AND id = ANY($2) AND #{unfilled}
              ORDER BY id FOR UPDATE SKIP LOCKED)
          """,
          ids
        )

        fill(network, table, unfilled, List.last(ids))
    end
  end

  # what was skipped or failed, a row at a time: one lock at once cannot deadlock. Answers how many are left.
  defp fill_one_by_one(network, table, unfilled) do
    for id <- unfilled_ids(network, table, unfilled, "", nil) do
      attempt(
        network,
        "UPDATE knowledge.#{table} SET data = data WHERE network_id = $1 AND id = ANY($2)",
        [id]
      )
    end

    length(unfilled_ids(network, table, unfilled, "", nil))
  end

  defp unfilled_ids(network, table, unfilled, after_id, limit) do
    sql = """
    SELECT id FROM knowledge.#{table}
     WHERE network_id = $1 AND #{unfilled} AND id > $2 ORDER BY id LIMIT $3
    """

    network |> as_network(sql, [network, after_id, limit]) |> List.flatten()
  end

  defp attempt(network, sql, ids) do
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

  defp warn(_table, 0), do: :ok

  defp warn(table, left),
    do:
      Logger.warning(
        "knowledge.#{table}: #{left} row(s) could not be filled; the lists read them from `data`"
      )
end
