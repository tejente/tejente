defmodule Tejente.Knowledge.Test.LexicalReference do
  @moduledoc """
  What the search by words and its table of words are compared with (PF42, PF43, SPRINT-175): the query the
  search sent while it read `lexical_index`, and the words that the rows of `lexical_index` have.
  """
  alias Tejente.Knowledge.Shared.Infrastructure.Repo

  @search """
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

  @doc "What the old query answers, with the filter of the port."
  def search(network, query, k, filter) do
    Repo.query!(@search, [
      network,
      query,
      filter[:areas],
      filter[:kinds] && Enum.map(filter.kinds, &Atom.to_string/1),
      Enum.map(filter[:origins] || [:text], &Atom.to_string/1),
      k
    ]).rows
    |> Enum.map(fn [id, score] -> %{id: id, score: score} end)
  end

  @doc "The rows the table of words has to hold for the rows of `lexical_index`, sorted."
  def expected_words do
    rows("""
    SELECT l.network_id, word, l.seq, COALESCE(l.claim_id, l.id), l.area, l.kind, COALESCE(l.origin, 'text')
      FROM knowledge.lexical_index l CROSS JOIN LATERAL unnest(tsvector_to_array(l.tsv)) AS word
    """)
  end

  @doc "The rows the table of words holds, sorted."
  def words,
    do:
      rows(
        "SELECT network_id, word, seq, claim_id, area, kind, origin FROM knowledge.lexical_words"
      )

  defp rows(sql), do: Repo.query!(sql).rows |> Enum.sort()
end
