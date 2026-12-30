defmodule Tejente.Knowledge.Postgres.LexicalWordsTest do
  # PF42, PF43 (SPRINT-175, ADR-147): the table of words that the search by words reads, kept by a trigger of
  # `lexical_index`.
  use ExUnit.Case, async: true

  alias Ecto.Adapters.SQL.Sandbox
  alias Tejente.Knowledge.Search.Infrastructure.EctoLexicalIndex, as: Index
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.LexicalReference, as: Reference
  alias Tejente.Knowledge.Test.QueryCount

  @moduletag :postgres

  @areas ["building", "regulations", "projects"]
  # accents, numbers, what looks like a number, and words that only differ in what `tejente_words` removes
  @vocabulary ~w(la el de obra muro fachada aislamiento lana mineral máxima maxima MÁXIMA reunión cubierta
                 epdm 1e5 1e5n n 100000 0,41 db-he ñandú ø straße x2y 007 a1 1a transmitancia zona b)
  @questions [
    "",
    " ",
    "!?",
    "de de de",
    "DE obra, obra",
    "maxima máxima MAXIMA",
    "1e5 100000 0,41"
  ]

  setup do
    :ok = Sandbox.checkout(Repo)
    :rand.seed(:exsss, {17, 5, 2026})
    :ok
  end

  defp network, do: "words-#{System.unique_integer([:positive])}"
  defp scope(network), do: Scope.new(network, nil)

  defp put(network, id, text, meta \\ %{}) do
    meta = Map.merge(%{area: "building", kind: :claim}, meta)
    :ok = Index.upsert(scope(network), id, text, meta)
  end

  # a common word comes much more often than a rare one
  defp word,
    do: Enum.at(@vocabulary, trunc(:math.pow(length(@vocabulary), :rand.uniform())) - 1)

  defp text(words), do: Enum.map_join(1..words//1, " ", fn _ -> word() end)

  # `claims` claims, some with phrasings, in several areas and of two kinds; some moved, changed or removed
  defp seed(network, claims) do
    for n <- 1..claims do
      id = "c#{n}"
      meta = %{area: Enum.random([nil | @areas]), kind: Enum.random([:claim, :claim, :gap, nil])}
      put(network, id, text(Enum.random(1..12)), meta)
      if rem(n, 4) == 0, do: phrasings(network, id, meta)
      then_write(network, id, meta, n)
    end
  end

  defp phrasings(network, id, meta) do
    meta = Map.merge(meta, %{claim_id: id, origin: :alias})
    for q <- 1..2, do: put(network, "#{id}#q#{q}", text(5), meta)
  end

  # what a later write does to one claim in every few
  defp then_write(network, id, _meta, n) when rem(n, 9) == 0,
    do: :ok = Index.set_area(scope(network), id, Enum.random(@areas), 2)

  defp then_write(network, id, meta, n) when rem(n, 11) == 0,
    do: :ok = put(network, id, text(3), meta)

  defp then_write(network, id, _meta, n) when rem(n, 13) == 0,
    do: :ok = Index.remove(scope(network), id)

  defp then_write(network, id, _meta, n) when rem(n, 8) == 0,
    do: :ok = Index.remove_aliases(scope(network), id)

  defp then_write(_network, _id, _meta, _n), do: :ok

  defp question do
    case :rand.uniform(10) do
      1 -> Enum.random(@questions)
      2 -> "nothing-has-this #{word()}"
      _ -> text(Enum.random(1..10))
    end
  end

  defp filter do
    %{}
    |> maybe(:areas, fn -> Enum.take_random(@areas, Enum.random(0..2)) end)
    |> maybe(:kinds, fn -> Enum.take_random([:claim, :gap], Enum.random(1..2)) end)
    |> maybe(:origins, fn -> Enum.take_random([:text, :alias], Enum.random(1..2)) end)
  end

  defp maybe(filter, key, value),
    do: if(:rand.uniform(2) == 1, do: Map.put(filter, key, value.()), else: filter)

  # both searches of the adapter, one question and many, against the query on `lexical_index`
  defp assert_same(networks, questions) do
    for n <- 1..questions do
      network = Enum.random(networks)
      filter = filter()
      k = Enum.random([1, 5, 50])
      asked = [question(), question(), Enum.random(@questions)]
      expected = Enum.map(asked, &Reference.search(network, &1, k, filter))

      assert Index.search_each(scope(network), asked, k, filter) == expected,
             "question #{n}: #{inspect({asked, k, filter})}"

      assert Index.search(scope(network), hd(asked), k, filter) == hd(expected)
    end
  end

  defp seeded(claims) do
    for claims <- claims do
      network = network()
      seed(network, claims)
      network
    end
  end

  test "PF43 the search answers as the query on lexical_index, with and without filters" do
    assert_same(seeded([40, 15]), 25)
  end

  # left out of the default run, as the saved answers are: it proved the change (`mix test --only saved_answers`)
  @tag :saved_answers
  @tag timeout: 300_000
  test "PF43 the search answers as the query on lexical_index, 400 random questions in three networks" do
    assert_same(seeded([600, 150, 40]), 200)
  end

  # as the fill leaves a row it could not write; a write under way meanwhile leaves it written too
  defp list(network, id),
    do:
      Repo.query!(
        "INSERT INTO knowledge.lexical_words_pending (network_id, id) VALUES ($1, $2)",
        [network, id]
      )

  defp unwrite(network, id),
    do:
      Repo.query!(
        "DELETE FROM knowledge.lexical_words w USING knowledge.lexical_index l " <>
          "WHERE l.network_id = $1 AND l.id = $2 AND w.network_id = l.network_id AND w.seq = l.seq",
        [network, id]
      )

  defp listed(network),
    do:
      Repo.query!(
        "SELECT id FROM knowledge.lexical_words_pending WHERE network_id = $1 ORDER BY 1",
        [network]
      ).rows
      |> List.flatten()

  test "PF43 with texts listed as without words the search answers as the query on lexical_index" do
    networks = seeded([40, 15])

    for network <- networks do
      %{rows: ids} =
        Repo.query!("SELECT id FROM knowledge.lexical_index WHERE network_id = $1 ORDER BY id", [
          network
        ])

      for [id] <- ids, :rand.uniform(3) == 1 do
        list(network, id)
        if :rand.uniform(2) == 1, do: unwrite(network, id)
      end

      # one whose row is gone
      list(network, "nobody")
    end

    assert_same(networks, 25)
  end

  test "PF43 with no text listed neither search reads lexical_index" do
    [network] = seeded([20])

    {_, statements} =
      QueryCount.count(fn ->
        Index.search(scope(network), "de obra", 5, %{})
        Index.search_each(scope(network), ["de", "muro 1e5n"], 5, %{})
      end)

    searches = Enum.filter(statements, &(&1.sql =~ "knowledge.lexical_words w"))
    assert length(searches) == 2

    for %{sql: sql, params: params} <- searches do
      plan =
        "EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF) #{sql}"
        |> Repo.query!(params)
        |> Map.fetch!(:rows)
        |> List.flatten()

      reads = Enum.filter(plan, &(&1 =~ ~r/ on lexical_index\b/))
      assert reads != []
      for line <- reads, do: assert(line =~ "(never executed)", Enum.join(plan, "\n"))
    end
  end

  test "PF42 a text listed leaves the list when its words are written or it is removed" do
    [network, other] = [network(), network()]

    for n <- [network, other], id <- ["c1", "c2"] do
      put(n, id, "the outer wall")
      unwrite(n, id)
      list(n, id)
    end

    # the same words: nothing is written, so it stays listed
    put(network, "c1", "the outer wall")
    assert listed(network) == ["c1", "c2"]

    put(network, "c1", "the inner wall")
    :ok = Index.remove(scope(network), "c2")
    assert listed(network) == []
    assert listed(other) == ["c1", "c2"]

    list(network, "c3")
    put(network, "c3", "a new one")
    assert listed(network) == []
  end

  test "PF43 accents, numbers, repeated words, no word and a word of every text answer as before" do
    network = network()
    put(network, "c1", "de la Reunión: máxima 1e5 y 100000, 0,41 en DB-HE")
    put(network, "c2", "de de de obra obra")
    put(network, "c3", "de maxima ñandú straße ø x2y 007")
    put(network, "c4", "de " <> String.duplicate("z", 2100))

    for question <- @questions ++ ["de", "reunion 1e5", "0 41", "db he", "nandu STRASSE ø 007"],
        k <- [1, 10] do
      assert Index.search(scope(network), question, k, %{}) ==
               Reference.search(network, question, k, %{}),
             question
    end

    assert [%{id: "c1", score: 4}, %{id: "c2"}, %{id: "c3"}, %{id: "c4"}] =
             Index.search(scope(network), "de reunion 1e5 100000", 10, %{})

    # longer than a `tsvector` keeps: no text has it
    assert Index.search(scope(network), String.duplicate("z", 2100), 10, %{}) == []
  end

  test "PF43 a word the parser splits in two counts only for a text that has both" do
    network = network()
    put(network, "both", "1e5n")
    put(network, "apart", "n of 1e5")
    put(network, "number", "1e5 only")
    put(network, "letter", "only n")

    for question <- ["1e5n", "1e5n 1e5", "1e5n n only"] do
      assert Index.search(scope(network), question, 10, %{}) ==
               Reference.search(network, question, 10, %{}),
             question
    end

    assert Index.search(scope(network), "1e5n", 10, %{}) ==
             [%{id: "both", score: 1}, %{id: "apart", score: 1}]
  end

  test "PF42 the words are those of lexical_index after adding, changing, moving and removing" do
    [network, other] = seeded([60, 10])
    assert Reference.words() == Reference.expected_words()
    assert Reference.words() != []

    put(network, "kept", "a text that goes away", %{claim_id: "kept"})
    put(network, "kept#q1", "its phrasing", %{claim_id: "kept", origin: :alias})
    put(network, "kept", "another wording", %{claim_id: "kept"})
    :ok = Index.set_area(scope(network), "kept", "projects", 2)
    assert Reference.words() == Reference.expected_words()

    :ok = Index.remove(scope(network), "kept")
    assert Reference.words() == Reference.expected_words()
    refute Enum.any?(Reference.words(), &match?([^network, _, _, "kept" | _], &1))

    Repo.query!("DELETE FROM knowledge.lexical_index WHERE network_id = $1", [other])
    refute Enum.any?(Reference.words(), &match?([^other | _], &1))
  end

  test "PF42 a write that changes nothing the table holds writes no word again" do
    network = network()
    put(network, "c1", "the outer wall", %{version: 1})
    written = fn -> words_of(network, "xmin::text || ' ' || ctid::text") end
    before = written.()

    put(network, "c1", "the outer wall", %{version: 2})
    :ok = Index.set_area(scope(network), "c1", "building", 3)
    assert written.() == before

    :ok = Index.set_area(scope(network), "c1", "projects", 4)
    assert words_of(network, "DISTINCT area") == ["projects"]
  end

  defp words_of(network, column) do
    Repo.query!(
      "SELECT #{column} FROM knowledge.lexical_words WHERE network_id = $1 ORDER BY 1",
      [network]
    ).rows
    |> List.flatten()
  end

  # random letters do not compress, so the entry of the index is as large as it gets
  defp letters(length),
    do: for(_ <- 1..length, into: "", do: <<Enum.random(?a..?z)>>)

  test "PF42 the longest word a text can have, with long network, area and claim names, is written and found" do
    network = String.pad_trailing(network(), 63, "x")
    {long, area, claim} = {letters(2047), letters(200), letters(200)}

    put(network, claim, "wall #{long}", %{area: area, kind: :claim})

    assert Enum.sort(words_of(network, "word")) == Enum.sort([long, "wall"])
    assert [%{score: 2}] = Index.search(scope(network), "wall #{long}", 5, %{areas: [area]})
  end

  test "PF43 as the app role a network reads no word of another, and none without a network" do
    [network, other] = seeded([8, 8])
    for n <- [network, other], do: list(n, "nobody")

    count = fn setting, asked ->
      {:ok, count} =
        Repo.transaction(fn ->
          Repo.query!(
            "SELECT set_config('app.network_id', $1, true), set_config('role', 'tejente_app', true)",
            [setting]
          )

          %{rows: [[count]]} =
            Repo.query!("SELECT count(*) FROM knowledge.lexical_words WHERE network_id = $1", [
              asked
            ])

          Repo.query!("RESET ROLE")
          count
        end)

      count
    end

    listed = fn setting, asked ->
      {:ok, count} =
        Repo.transaction(fn ->
          Repo.query!(
            "SELECT set_config('app.network_id', $1, true), set_config('role', 'tejente_app', true)",
            [setting]
          )

          %{rows: [[count]]} =
            Repo.query!(
              "SELECT count(*) FROM knowledge.lexical_words_pending WHERE network_id = $1",
              [asked]
            )

          Repo.query!("RESET ROLE")
          count
        end)

      count
    end

    assert listed.(network, network) == 1
    assert listed.(network, other) == 0
    assert listed.("", network) == 0
    assert count.(network, network) > 0
    assert count.(network, other) == 0
    assert count.("", network) == 0
  end
end
