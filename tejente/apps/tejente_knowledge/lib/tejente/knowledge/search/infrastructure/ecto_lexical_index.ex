defmodule Tejente.Knowledge.Search.Infrastructure.EctoLexicalIndex do
  @moduledoc """
  Whole-word search over a generated `tsvector` with a GIN index (ADR-022). `knowledge.tejente_words` makes the
  same split for texts and queries: lowercase, no accents, no punctuation. Any word of the query matches;
  score = how many of them the text has.

  A claim can own its own wording and the phrasings generated for it (ADR-039). Each is a
  row; the search groups by `claim_id` and keeps the best row, so a phrasing never makes a
  claim count twice.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.LexicalIndex

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  # the most questions searched by one statement: in a large network each takes about half a second
  @at_once 6

  @impl true
  def upsert(tx, id, text, meta) do
    Sql.run(
      """
      INSERT INTO knowledge.lexical_index (network_id, id, claim_id, origin, area, kind, meta, text)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
      ON CONFLICT (network_id, id) DO UPDATE
      SET claim_id = $3, origin = $4, area = $5, kind = $6, meta = $7, text = $8
      """,
      [
        Sql.network(tx),
        id,
        meta[:claim_id] || id,
        Atom.to_string(meta[:origin] || :text),
        meta[:area],
        meta[:kind] && Atom.to_string(meta.kind),
        Codec.encode(meta),
        text
      ]
    )

    :ok
  end

  @impl true
  def remove(tx, id) do
    Sql.run(
      "DELETE FROM knowledge.lexical_index WHERE network_id = $1 AND (claim_id = $2 OR id = $2)",
      [Sql.network(tx), id]
    )

    :ok
  end

  @impl true
  def remove_aliases(tx, claim_id) do
    Sql.run(
      "DELETE FROM knowledge.lexical_index WHERE network_id = $1 AND claim_id = $2 AND origin = 'alias'",
      [Sql.network(tx), claim_id]
    )

    :ok
  end

  @impl true
  def set_area(tx, claim_id, area, version) do
    Sql.run(
      """
      UPDATE knowledge.lexical_index
      SET area = $3, meta = jsonb_set(meta, '{"$am","version"}', to_jsonb($4::int))
      WHERE network_id = $1 AND (claim_id = $2 OR id = $2)
      """,
      [Sql.network(tx), claim_id, area, version]
    )

    :ok
  end

  @impl true
  def alias_version(scope, claim_id) do
    case Sql.rows(
           """
           SELECT meta FROM knowledge.lexical_index
           WHERE network_id = $1 AND claim_id = $2 AND origin = 'alias' LIMIT 1
           """,
           [Sql.network(scope), claim_id]
         ) do
      [[meta]] -> Codec.decode(meta)[:version]
      [] -> nil
    end
  end

  @impl true
  def alias_questions(scope, claim_id) do
    """
    SELECT text FROM knowledge.lexical_index
    WHERE network_id = $1 AND claim_id = $2 AND origin = 'alias'
      AND id NOT LIKE '%#src' AND id NOT LIKE '%#none'
    ORDER BY id
    """
    |> Sql.rows([Sql.network(scope), claim_id])
    |> List.flatten()
  end

  @impl true
  def claims_with_aliases(scope, areas) do
    """
    SELECT l.area, c.data->'f'->>'visibility', count(DISTINCT l.claim_id)::int
    FROM knowledge.lexical_index l
    JOIN knowledge.claims c ON c.network_id = $1 AND c.id = l.claim_id
    WHERE l.network_id = $1 AND l.origin = 'alias' AND l.id NOT LIKE '%#none'
      AND ($2::text[] IS NULL OR l.area = ANY($2))
    GROUP BY 1, 2
    """
    |> Sql.rows([Sql.network(scope), areas])
    # sorted here: the database's collation need not order as the in-memory adapter does
    |> Enum.sort()
    |> Enum.map(fn [area, visibility, count] ->
      %{area: area, visibility: visibility, count: count}
    end)
  end

  @impl true
  def search(scope, query, k, filter) do
    """
    SELECT claim_id, max(score) AS score FROM (
      SELECT COALESCE(l.claim_id, l.id) AS claim_id, l.seq,
             count(DISTINCT words.word)::int AS score
      FROM (
        SELECT DISTINCT word FROM unnest(string_to_array(knowledge.tejente_words($2), ' ')) AS word
        WHERE word <> ''
      ) words
      JOIN knowledge.lexical_index l ON l.tsv @@ plainto_tsquery('simple', words.word)
      WHERE l.network_id = $1
        AND ($3::text[] IS NULL OR l.area = ANY($3))
        AND ($4::text[] IS NULL OR l.kind = ANY($4))
        AND COALESCE(l.origin, 'text') = ANY($5::text[])
      GROUP BY l.id, l.seq, COALESCE(l.claim_id, l.id)
    ) rows
    GROUP BY claim_id
    ORDER BY score DESC, min(seq)
    LIMIT $6
    """
    |> Sql.rows([
      Sql.network(scope),
      query,
      filter[:areas],
      filter[:kinds] && Enum.map(filter.kinds, &Atom.to_string/1),
      origins(filter),
      k
    ])
    |> Enum.map(fn [id, score] -> %{id: id, score: score} end)
  end

  @impl true
  def search_each(_scope, [], _k, _filter), do: []

  # Each question is searched on its own inside the statement, and by words that reads the whole index: in
  # several statements the answer is the same and none holds its connection past what it may (PF29).
  def search_each(scope, queries, k, filter),
    do: queries |> Enum.chunk_every(@at_once) |> Enum.flat_map(&searched(scope, &1, k, filter))

  defp searched(scope, queries, k, filter) do
    rows =
      """
      SELECT q.n, h.claim_id, h.score
      FROM unnest($2::text[]) WITH ORDINALITY AS q(query, n)
      CROSS JOIN LATERAL (
        SELECT claim_id, max(score) AS score, min(seq) AS first FROM (
          SELECT COALESCE(l.claim_id, l.id) AS claim_id, l.seq,
                 count(DISTINCT words.word)::int AS score
          FROM (
            SELECT DISTINCT word FROM unnest(string_to_array(knowledge.tejente_words(q.query), ' ')) AS word
            WHERE word <> ''
          ) words
          JOIN knowledge.lexical_index l ON l.tsv @@ plainto_tsquery('simple', words.word)
          WHERE l.network_id = $1
            AND ($3::text[] IS NULL OR l.area = ANY($3))
            AND ($4::text[] IS NULL OR l.kind = ANY($4))
            AND COALESCE(l.origin, 'text') = ANY($5::text[])
          GROUP BY l.id, l.seq, COALESCE(l.claim_id, l.id)
        ) rows
        GROUP BY claim_id
        ORDER BY score DESC, first
        LIMIT $6
      ) h
      ORDER BY q.n, h.score DESC, h.first
      """
      |> Sql.rows([
        Sql.network(scope),
        queries,
        filter[:areas],
        filter[:kinds] && Enum.map(filter.kinds, &Atom.to_string/1),
        origins(filter),
        k
      ])
      |> Enum.group_by(fn [n | _] -> n end, fn [_, id, score] -> %{id: id, score: score} end)

    for n <- 1..length(queries), do: Map.get(rows, n, [])
  end

  defp origins(filter) do
    case filter[:origins] do
      nil -> ["text"]
      origins -> Enum.map(origins, &Atom.to_string/1)
    end
  end
end
