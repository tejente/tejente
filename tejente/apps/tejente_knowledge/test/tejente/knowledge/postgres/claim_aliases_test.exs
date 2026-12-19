defmodule Tejente.Knowledge.Postgres.ClaimAliasesTest do
  # PostgreSQL only: the alias rows of ADR-039 are grouped by claim in SQL.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  @dimensions Application.compile_env!(:tejente_knowledge, :embedding_dimensions)

  defp vector(at), do: Enum.map(0..(@dimensions - 1), &if(&1 == at, do: 1.0, else: 0.0))

  defp meta(claim, origin, extra \\ %{}),
    do: Map.merge(%{area: "a", kind: :claim, model: "m", claim_id: claim, origin: origin}, extra)

  defp seed(d) do
    d.uow.in_area(d.scope, "a", fn tx ->
      d.vectors.upsert(tx, "c1", vector(0), meta("c1", :text))
      d.vectors.upsert(tx, "c1#q1", vector(1), meta("c1", :alias, %{version: 1}))
      d.vectors.upsert(tx, "c2#q1", vector(1), meta("c2", :alias, %{version: 1}))
      d.lexical.upsert(tx, "c2#q1", "which sealant for c2", meta("c2", :alias, %{version: 1}))
      d.lexical.upsert(tx, "c1", "flat roof epdm", meta("c1", :text))

      d.lexical.upsert(
        tx,
        "c1#q1",
        "which membrane goes on the deck",
        meta("c1", :alias, %{version: 1})
      )
    end)
  end

  test "PA1 nearest returns one hit per claim, its best score, and hides aliases by default" do
    d = Postgres.world(areas: [], actors: []).d
    seed(d)

    assert [%{id: "c1", score: score}] =
             d.vectors.nearest(d.scope, vector(1), 5, %{kinds: [:claim]})

    assert score == 0.0

    both =
      d.vectors.nearest(d.scope, vector(1), 5, %{kinds: [:claim], origins: [:text, :alias]})

    assert both |> Enum.map(& &1.id) |> Enum.sort() == ["c1", "c2"]
    assert Enum.all?(both, &(&1.score == 1.0))
  end

  test "PA2 the lexical index groups by claim and hides aliases by default" do
    d = Postgres.world(areas: [], actors: []).d
    seed(d)

    # "membrane" only appears in the alias row.
    assert d.lexical.search(d.scope, "membrane", 5, %{kinds: [:claim]}) == []

    assert [%{id: "c1", score: 1}] =
             d.lexical.search(d.scope, "membrane", 5, %{
               kinds: [:claim],
               origins: [:text, :alias]
             })
  end

  test "PA3 remove takes the text row and its aliases; remove_aliases keeps the text row" do
    d = Postgres.world(areas: [], actors: []).d
    seed(d)

    d.uow.in_area(d.scope, "a", fn tx ->
      :ok = d.vectors.remove_aliases(tx, "c1")
      :ok = d.lexical.remove_aliases(tx, "c1")
    end)

    assert d.lexical.alias_version(d.scope, "c1") == nil

    # The text row stays and no alias of c1 is left (c2's alias is out of the default filter).
    hits = d.vectors.nearest(d.scope, vector(0), 5, %{kinds: [:claim]})
    assert Enum.map(hits, & &1.id) == ["c1"]

    d.uow.in_area(d.scope, "a", fn tx -> d.vectors.remove(tx, "c1") end)

    refute Enum.any?(
             d.vectors.nearest(d.scope, vector(0), 5, %{origins: [:text, :alias]}),
             &(&1.id == "c1")
           )
  end

  test "PA4 alias_version reads the version the rows were indexed for" do
    d = Postgres.world(areas: [], actors: []).d
    seed(d)

    assert d.lexical.alias_version(d.scope, "c1") == 1
    assert d.lexical.alias_version(d.scope, "c2") == 1
    assert d.lexical.alias_version(d.scope, "c3") == nil
  end
end
