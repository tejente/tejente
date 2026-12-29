defmodule Tejente.Knowledge.Search.Infrastructure.EctoVectorIndex do
  @moduledoc """
  Vectors of claims and gaps in pgvector with an HNSW index on cosine distance
  (ADR-019/022). Score = cosine similarity. Of the filter
  `areas`, `kinds` and `origins` apply; the core filters the rest on the loaded claims.

  A claim owns one row per phrasing (ADR-039): `id = claim_id#q<n>`; retrieval overfetches
  by distance and groups by `claim_id` with `MAX(score)`, so a claim with several phrasings
  never weighs more than a claim with one.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.VectorIndex

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  # A claim owns its text row plus up to three phrasings and the excerpt: 4 rows per claim.
  # the most vectors searched by one statement: in a large network each takes some tens of milliseconds
  @at_once 40
  @overfetch 4

  @impl true
  def upsert(tx, id, vector, meta) do
    Sql.run(
      """
      INSERT INTO knowledge.vector_index
        (network_id, id, claim_id, origin, area, kind, meta, model, embedding)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9::text::vector)
      ON CONFLICT (network_id, id) DO UPDATE
      SET claim_id = $3, origin = $4, area = $5, kind = $6, meta = $7, model = $8,
          embedding = $9::text::vector
      """,
      [
        Sql.network(tx),
        id,
        meta[:claim_id] || id,
        Atom.to_string(meta[:origin] || :text),
        meta[:area],
        meta[:kind] && Atom.to_string(meta.kind),
        Codec.encode(meta),
        meta.model,
        Sql.vector(vector)
      ]
    )

    :ok
  end

  @impl true
  def remove(tx, id) do
    Sql.run(
      "DELETE FROM knowledge.vector_index WHERE network_id = $1 AND (claim_id = $2 OR id = $2)",
      [Sql.network(tx), id]
    )

    :ok
  end

  @impl true
  def remove_aliases(tx, claim_id) do
    Sql.run(
      "DELETE FROM knowledge.vector_index WHERE network_id = $1 AND claim_id = $2 AND origin = 'alias'",
      [Sql.network(tx), claim_id]
    )

    :ok
  end

  @impl true
  def set_area(tx, claim_id, area, version) do
    Sql.run(
      """
      UPDATE knowledge.vector_index
      SET area = $3, meta = jsonb_set(meta, '{"$am","version"}', to_jsonb($4::int))
      WHERE network_id = $1 AND (claim_id = $2 OR id = $2)
      """,
      [Sql.network(tx), claim_id, area, version]
    )

    :ok
  end

  @impl true
  def indexed(_scope, []), do: []

  def indexed(scope, ids) do
    "SELECT id FROM knowledge.vector_index WHERE network_id = $1 AND id = ANY($2)"
    |> Sql.rows([Sql.network(scope), ids])
    |> List.flatten()
  end

  # The rows are picked first (by primary key) and only then ordered: the approximate index filters after it
  # searches, so it could lose a handful of pointers among many claims.
  @impl true
  def nearest(scope, vector, k, %{ids: ids} = filter) do
    """
    WITH picked AS MATERIALIZED (
      SELECT COALESCE(claim_id, id) AS claim_id, embedding
      FROM knowledge.vector_index
      WHERE network_id = $1 AND id = ANY($3) AND ($4::text[] IS NULL OR kind = ANY($4))
    )
    SELECT claim_id, max(1 - (embedding <=> $2::text::vector)) AS score
    FROM picked
    GROUP BY claim_id
    ORDER BY score DESC
    LIMIT $5
    """
    |> Sql.rows([
      Sql.network(scope),
      Sql.vector(vector),
      ids,
      filter[:kinds] && Enum.map(filter.kinds, &Atom.to_string/1),
      k
    ])
    |> Enum.map(fn [id, score] -> %{id: id, score: score} end)
  end

  def nearest(scope, vector, k, filter) do
    """
    SELECT claim_id, max(score) AS score FROM (
      SELECT COALESCE(claim_id, id) AS claim_id, seq, 1 - (embedding <=> $2::text::vector) AS score
      FROM knowledge.vector_index
      WHERE network_id = $1
        AND ($3::text[] IS NULL OR area = ANY($3))
        AND ($4::text[] IS NULL OR kind = ANY($4))
        AND COALESCE(origin, 'text') = ANY($5::text[])
      ORDER BY embedding <=> $2::text::vector
      LIMIT $6
    ) hits
    GROUP BY claim_id
    ORDER BY score DESC, min(seq)
    LIMIT $7
    """
    |> Sql.nearest_rows([
      Sql.network(scope),
      Sql.vector(vector),
      filter[:areas],
      filter[:kinds] && Enum.map(filter.kinds, &Atom.to_string/1),
      origins(filter),
      k * @overfetch,
      k
    ])
    |> Enum.map(fn [id, score] -> %{id: id, score: score} end)
  end

  @impl true
  def nearest_each(_scope, [], _k, _filter), do: []

  # Each vector is searched on its own inside the statement: in several statements the answer is the same and
  # none holds its connection past what it may (PF29).
  def nearest_each(scope, vectors, k, filter),
    do: vectors |> Enum.chunk_every(@at_once) |> Enum.flat_map(&search_each(scope, &1, k, filter))

  # the texts become vectors once, in the list: cast where they are compared, each would be read for every row
  defp search_each(scope, vectors, k, filter) do
    rows =
      """
      SELECT q.n, h.claim_id, h.score
      FROM unnest($2::text[]::vector[]) WITH ORDINALITY AS q(v, n)
      CROSS JOIN LATERAL (
        SELECT claim_id, max(score) AS score, min(seq) AS first FROM (
          SELECT COALESCE(claim_id, id) AS claim_id, seq, 1 - (embedding <=> q.v) AS score
          FROM knowledge.vector_index
          WHERE network_id = $1
            AND ($3::text[] IS NULL OR area = ANY($3))
            AND ($4::text[] IS NULL OR kind = ANY($4))
            AND COALESCE(origin, 'text') = ANY($5::text[])
          ORDER BY embedding <=> q.v
          LIMIT $6
        ) hits
        GROUP BY claim_id
        ORDER BY score DESC, first
        LIMIT $7
      ) h
      ORDER BY q.n, h.score DESC, h.first
      """
      |> Sql.nearest_rows([
        Sql.network(scope),
        Enum.map(vectors, &Sql.vector/1),
        filter[:areas],
        filter[:kinds] && Enum.map(filter.kinds, &Atom.to_string/1),
        origins(filter),
        k * @overfetch,
        k
      ])
      |> Enum.group_by(fn [n | _] -> n end, fn [_, id, score] -> %{id: id, score: score} end)

    for n <- 1..length(vectors), do: Map.get(rows, n, [])
  end

  @impl true
  def models(_scope) do
    "SELECT DISTINCT model FROM knowledge.vector_index ORDER BY model"
    |> Sql.instance_rows([])
    |> List.flatten()
  end

  # pgvector keeps the size of a column in its type modifier, -1 when it has none
  @impl true
  def dimensions(_scope) do
    """
    SELECT atttypmod FROM pg_attribute
    WHERE attrelid = 'knowledge.vector_index'::regclass AND attname = 'embedding'
    """
    |> Sql.instance_rows([])
    |> case do
      [[size]] when size > 0 -> size
      _ -> nil
    end
  end

  defp origins(filter) do
    case filter[:origins] do
      nil -> ["text"]
      origins -> Enum.map(origins, &Atom.to_string/1)
    end
  end
end
