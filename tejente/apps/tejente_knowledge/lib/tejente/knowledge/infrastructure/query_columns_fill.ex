defmodule Tejente.Knowledge.Infrastructure.QueryColumnsFill do
  @moduledoc """
  Fills, for the rows written before SPRINT-157, the columns the handoff list reads and the claim links of the
  works (PF21, ADR-146). A command of the operator (`TejenteWeb.Release.fill_query_columns/0`), after the
  migration: writing `data` again fires the triggers that fill them.

  Nothing depends on it to answer right, only to answer fast: the lists read an unfilled row from `data`. Each
  batch is a transaction of its own, as the app role of that network, so no lock is held for long, it can be
  stopped and run again, and a row somebody is writing is skipped (the trigger fills it).
  """
  alias Tejente.Knowledge.Shared.Infrastructure.Sql

  @batch 500

  # table => what an unfilled row looks like
  @tables [handoffs: "expires_at IS NULL", work_items: "claims_linked IS NULL"]

  @doc "Fills the rows of `networks`; answers how many of each table and how many are still unfilled."
  @spec run([String.t()], keyword()) :: %{
          handoffs: non_neg_integer(),
          work_items: non_neg_integer(),
          left: non_neg_integer()
        }
  def run(networks, opts \\ []) do
    batch = Keyword.get(opts, :batch, @batch)

    filled =
      Map.new(@tables, fn {table, unfilled} ->
        {table, Enum.sum(Enum.map(networks, &fill(&1, table, unfilled, batch, 0)))}
      end)

    left =
      for network <- networks, {table, unfilled} <- @tables, do: left(network, table, unfilled)

    Map.put(filled, :left, Enum.sum(left))
  end

  # walks the ids once, so it ends also when a row cannot be filled (it stays counted in `left`)
  defp fill(network, table, unfilled, batch, done, after_id \\ "") do
    sql = """
    UPDATE knowledge.#{table} SET data = data
     WHERE network_id = $1 AND id IN (
       SELECT id FROM knowledge.#{table}
        WHERE network_id = $1 AND #{unfilled} AND id > $2
        ORDER BY id LIMIT $3 FOR UPDATE SKIP LOCKED)
    RETURNING id
    """

    case List.flatten(Sql.rows(sql, [network, after_id, batch])) do
      [] -> done
      ids -> fill(network, table, unfilled, batch, done + length(ids), Enum.max(ids))
    end
  end

  defp left(network, table, unfilled) do
    [[count]] =
      Sql.rows("SELECT count(*) FROM knowledge.#{table} WHERE network_id = $1 AND #{unfilled}", [
        network
      ])

    count
  end
end
