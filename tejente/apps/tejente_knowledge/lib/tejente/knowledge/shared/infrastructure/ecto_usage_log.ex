defmodule Tejente.Knowledge.Shared.Infrastructure.EctoUsageLog do
  @moduledoc """
  Append-only query log (ADR-007/011/014). It takes a scope,
  never a transaction: usage is written on its own connection and never rolled
  back with a request.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.UsageLog

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def record(scope, entry) do
    Sql.run(
      """
      INSERT INTO knowledge.usage_log (network_id, at, areas, result_ids, data)
      VALUES ($1, $2, $3, $4, $5)
      """,
      [Sql.network(scope), entry.at, entry[:areas], entry.result_ids, Codec.encode(entry)]
    )

    :ok
  end

  @impl true
  def activity(scope, %{from: from, limit: limit} = f) do
    """
    SELECT seq, data #- '{$am,vector}' #- '{$am,candidates}' FROM knowledge.usage_log
    WHERE network_id = $1 AND at >= $2
      AND ($4::text IS NULL OR data #>> '{$am,actor}' = $4)
      AND (NOT $5::boolean OR NOT (data -> '$am' ? 'human'))
    ORDER BY seq DESC LIMIT $3
    """
    |> Sql.rows([Sql.network(scope), from, limit, f[:actor], f[:agent_made] == true])
    |> Enum.map(fn [seq, data] -> %{seq: seq, entry: Codec.decode(data)} end)
  end

  @impl true
  def answer_counts(scope, since) do
    """
    SELECT claim, count(*) FROM knowledge.usage_log, unnest(result_ids) AS claim
    WHERE network_id = $1 AND at >= $2
      AND data -> '$am' ->> 'answered' = 'true'
      AND (data -> '$am' -> 'kind' ->> '$a') IS DISTINCT FROM 'audit'
    GROUP BY claim
    """
    |> Sql.rows([Sql.network(scope), since])
    |> Map.new(fn [claim, n] -> {claim, n} end)
  end

  # A range of `usage_log_at`, and one row for each claim that answered in it.
  @impl true
  def answerers(scope, since, threshold) do
    """
    SELECT claim, (array_agg(DISTINCT data -> '$am' ->> 'actor'))[1:2]
    FROM knowledge.usage_log, jsonb_array_elements_text(COALESCE(
      data -> '$am' -> 'answered_by',
      (SELECT jsonb_agg(near -> '$am' -> 'id')
         FROM jsonb_array_elements(data -> '$am' -> 'candidates') AS near
        WHERE (near -> '$am' ->> 'score')::float8 >= $3
          AND near -> '$am' ->> 'id' = ANY(result_ids)),
      '[]'::jsonb)) AS claim
    WHERE network_id = $1 AND at >= COALESCE($2::timestamptz, '-infinity')
      AND data -> '$am' ->> 'answered' = 'true'
      AND (data -> '$am' -> 'kind' ->> '$a') IS DISTINCT FROM 'audit'
    GROUP BY claim
    """
    |> Sql.rows([Sql.network(scope), since, threshold])
    |> Enum.map(fn [claim, people] -> {claim, people} end)
  end

  @impl true
  def list(scope, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.usage_log
      WHERE network_id = $1
        AND ($2::text IS NULL OR $2 = ANY(areas))
        AND ($3::text IS NULL OR $3 = ANY(result_ids))
        AND ($4::timestamptz IS NULL OR at >= $4)
        AND ($5::timestamptz IS NULL OR at <= $5)
      ORDER BY seq
      """,
      [Sql.network(scope), f[:area], f[:claim], f[:from], f[:until]]
    )
  end
end
