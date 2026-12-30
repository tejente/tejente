defmodule Tejente.Knowledge.Search.Infrastructure.EctoLexicalIndex do
  @moduledoc """
  Whole-word search (ADR-022). `knowledge.tejente_words` makes the same split for texts and queries:
  lowercase, no accents, no punctuation. Any word of the query matches; score = how many of them the text has.

  The words of each text are those of its generated `tsvector`, one row each in `knowledge.lexical_words`,
  kept by a trigger of `lexical_index` (PF42); the search reads that table (PF43, ADR-147) and, of
  `lexical_index`, only the rows listed in `knowledge.lexical_words_pending`: those the migration that filled
  the table could not write (PF44).

  A claim can own its own wording and the phrasings generated for it (ADR-039). Each is a
  row; the search groups by `claim_id` and keeps the best row, so a phrasing never makes a
  claim count twice.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.LexicalIndex

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  # The most questions searched by one statement. In the large network of the bench each takes some 60 ms
  # (PF43), so a statement is far from the time a connection may be held; more in each would save one statement
  # in every 6 questions and nothing else, and leave less room for a larger network.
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
    SELECT claim_id, score FROM (#{claims("$2")}) hits
    ORDER BY score DESC, first
    """
    |> Sql.rows(params(scope, query, k, filter))
    |> Enum.map(fn [id, score] -> %{id: id, score: score} end)
  end

  @impl true
  def search_each(_scope, [], _k, _filter), do: []

  # Each question is searched on its own inside the statement: in several statements the answer is the same and
  # none holds its connection past what it may (PF29).
  def search_each(scope, queries, k, filter),
    do: queries |> Enum.chunk_every(@at_once) |> Enum.flat_map(&searched(scope, &1, k, filter))

  defp searched(scope, queries, k, filter) do
    rows =
      """
      SELECT q.n, h.claim_id, h.score
      FROM unnest($2::text[]) WITH ORDINALITY AS q(query, n)
      CROSS JOIN LATERAL (#{claims("q.query")}) h
      ORDER BY q.n, h.score DESC, h.first
      """
      |> Sql.rows(params(scope, queries, k, filter))
      |> Enum.group_by(fn [n | _] -> n end, fn [_, id, score] -> %{id: id, score: score} end)

    for n <- 1..length(queries), do: Map.get(rows, n, [])
  end

  # The claims of one question, whose text is the SQL `question`, best first. It is searched in
  # `lexical_words` (ADR-147): equality of text enters its index under row level security, `@@` enters none.
  #
  # A word of the question counts for a row that has every lexeme `plainto_tsquery` would ask for. Most words
  # of `tejente_words` give one (none when it is too long to be kept), and then the rows found by each word are
  # counted. Some give more, such as `1e5n`, which gives `1e5` and `n`, and two words may then share one: the
  # words are checked one by one.
  #
  # The rows listed as without words are read from `lexical_index`, each by its primary key, with the condition
  # the search had there. The lateral join reads nothing with an empty list, whatever the plan. A row both
  # written and listed gives the same score and `seq` twice, which the grouping by claim takes as one.
  defp claims(question) do
    """
    SELECT claim_id, max(score) AS score, min(seq) AS first FROM (
      WITH asked AS (
        SELECT word, tsvector_to_array(to_tsvector('simple', word)) AS lexemes
        FROM (
          SELECT DISTINCT word FROM unnest(string_to_array(knowledge.tejente_words(#{question}), ' ')) AS word
          WHERE word <> ''
        ) words
      )
      SELECT w.seq, w.claim_id,
             CASE WHEN (#{one_each()}) THEN count(*)
                  ELSE (SELECT count(*) FROM asked
                        WHERE cardinality(lexemes) > 0
                          AND lexemes <@ array_agg(w.word) FILTER (WHERE NOT (#{one_each()})))
             END::int AS score
      FROM knowledge.lexical_words w
      WHERE w.network_id = $1 AND w.word = ANY(ARRAY(SELECT unnest(lexemes) FROM asked))
        AND ($3::text[] IS NULL OR w.area = ANY($3))
        AND ($4::text[] IS NULL OR w.kind = ANY($4))
        AND w.origin = ANY($5::text[])
      GROUP BY w.seq, w.claim_id
      UNION ALL
      SELECT l.seq, COALESCE(l.claim_id, l.id),
             (SELECT count(*) FROM asked WHERE l.tsv @@ plainto_tsquery('simple', word))::int
      FROM knowledge.lexical_words_pending p
      CROSS JOIN LATERAL (
        SELECT seq, claim_id, id, tsv FROM knowledge.lexical_index
        WHERE network_id = $1 AND id = p.id
          AND ($3::text[] IS NULL OR area = ANY($3))
          AND ($4::text[] IS NULL OR kind = ANY($4))
          AND COALESCE(origin, 'text') = ANY($5::text[])
        OFFSET 0
      ) l
      WHERE p.network_id = $1
    ) rows
    WHERE score > 0
    GROUP BY claim_id
    ORDER BY score DESC, first
    LIMIT $6
    """
  end

  # whether no word of `asked` has two lexemes and no two have the same: then a row has as many words as rows
  defp one_each,
    do: """
    SELECT max(cardinality(lexemes)) <= 1 AND sum(cardinality(lexemes)) = count(DISTINCT lexemes[1]) FROM asked
    """

  defp params(scope, question, k, filter) do
    [
      Sql.network(scope),
      question,
      filter[:areas],
      filter[:kinds] && Enum.map(filter.kinds, &Atom.to_string/1),
      origins(filter),
      k
    ]
  end

  defp origins(filter) do
    case filter[:origins] do
      nil -> ["text"]
      origins -> Enum.map(origins, &Atom.to_string/1)
    end
  end
end
