defmodule Tejente.Knowledge.IndexAliasesTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Search.Application.{GetClaim, IndexAliases, IndexClaimAliases, Search}
  alias Tejente.Knowledge.Test.InMemory.{OMap, ScriptedLlm}

  @roof "Flat roof waterproofing uses EPDM membranes."
  # Its own phrasing, sharing no content word with the claim: only the alias can find it.
  @question "Which membrane goes on the deck?"

  defp with_questions(w, id, questions, excerpt \\ nil) do
    claim = claim(w, id)

    claim =
      %{claim | import: %{job: "job_1", questions: questions}}

    claim =
      if excerpt, do: %{claim | source: Map.put(claim.source, :excerpt, excerpt)}, else: claim

    :ok = w.d.claims.save(tx(w.d), claim)
    id
  end

  test "IO1 a phrasing from the import is indexed and makes the claim findable" do
    w = setup()
    id = active_claim(w, area: "building-solutions", text: @roof)
    with_questions(w, id, [@question])

    {:ok, %{answered: false}} = Search.run(w.d, "pedro", %{question: @question})

    assert {:ok, %{indexed: 1}} = IndexAliases.run(w.d, id)

    rows = OMap.entries(db(w).vectors) |> Map.new()
    alias_row = Map.fetch!(rows, "#{id}#q1")
    assert %{origin: :alias, claim_id: ^id, version: 1} = alias_row.meta
    assert Map.has_key?(rows, id)

    assert {:ok, %{answered: true}} = Search.run(w.d, "pedro", %{question: @question})
  end

  test "IO2 the source excerpt is indexed as a lexical alias only" do
    w = setup()
    id = active_claim(w, area: "building-solutions", text: @roof)
    with_questions(w, id, [@question], "The flat roof waterproofing is EPDM, laid in two layers.")

    assert {:ok, %{indexed: 1}} = IndexAliases.run(w.d, id)

    assert Map.has_key?(Map.new(OMap.entries(db(w).lexical)), "#{id}#src")
    refute Map.has_key?(Map.new(OMap.entries(db(w).vectors)), "#{id}#src")
  end

  test "IO3 the index is idempotent per version and a new version replaces the phrasings" do
    w = setup()
    id = active_claim(w, area: "building-solutions", text: @roof)
    with_questions(w, id, [@question])

    assert {:ok, %{indexed: 1}} = IndexAliases.run(w.d, id)
    assert {:ok, %{skipped: :current}} = IndexAliases.run(w.d, id)

    # A new version: the old phrasing must not survive.
    with_questions(w, id, ["What do we put on the roof deck?"])
    :ok = w.d.claims.save(tx(w.d), %{claim(w, id) | version: 2})

    assert {:ok, %{indexed: 1}} = IndexAliases.run(w.d, id)

    rows = Map.new(OMap.entries(db(w).vectors))
    refute Map.has_key?(rows, "#{id}#q1") and rows["#{id}#q1"].meta[:version] == 1
    assert rows["#{id}#q1"].meta[:version] == 2
    assert w.d.lexical.alias_version(w.d.scope, id) == 2
  end

  test "IO4 a claim that is not active gets no aliases" do
    w = setup()
    id = active_claim(w, area: "projects", text: @roof)
    with_questions(w, id, [@question])
    :ok = w.d.claims.save(tx(w.d), %{claim(w, id) | state: :archived})

    assert {:ok, %{skipped: :not_active}} = IndexAliases.run(w.d, id)
    refute Enum.any?(OMap.entries(db(w).vectors), fn {row, _} -> row == "#{id}#q1" end)
  end

  test "IO5 the sweep indexes what is missing, skips what is current and can be turned off" do
    w = setup()
    id = active_claim(w, area: "building-solutions", text: @roof)
    with_questions(w, id, [@question])

    assert {:ok, %{checked: 1, indexed: 1, skipped: 0}} = IndexClaimAliases.run(w.d)
    assert {:ok, %{checked: 1, indexed: 0, skipped: 1}} = IndexClaimAliases.run(w.d)

    off = %{w | d: %{w.d | config: Map.put(w.d.config, :index_aliases, false)}}
    assert {:ok, %{checked: 0}} = IndexClaimAliases.run(off.d)
  end

  test "IO6 a claim with nothing to index leaves a marker; a missing model is retried" do
    w = setup()
    id = active_claim(w, area: "building-solutions", text: @roof)

    # No model and nothing from an import: nothing is written, so a later tick tries again.
    assert {:ok, %{skipped: :no_model, indexed: 0}} = IndexAliases.run(w.d, id)
    assert w.d.lexical.alias_version(w.d.scope, id) == nil

    # The model answers, no phrasing survives the round trip and there is no excerpt:
    # the marker records the version so the sweep stops asking.
    for n <- 1..3,
        do: active_claim(w, area: "building-solutions", text: "zebra quantum banana rule #{n}")

    with_questions(w, id, ["zebra quantum banana?"], "")

    assert {:ok, %{indexed: 0, dropped: 1}} = IndexAliases.run(w.d, id)
    assert w.d.lexical.alias_version(w.d.scope, id) == 1
    assert {:ok, %{skipped: :current}} = IndexAliases.run(w.d, id)
  end

  test "IO7 the sweep takes at most alias_batch claims per tick" do
    w = Tejente.Knowledge.Test.Fixture.setup(config: [alias_batch: 2])
    for n <- 1..4, do: active_claim(w, area: "building-solutions", text: "#{@roof} #{n}")

    assert {:ok, %{checked: 2}} = IndexClaimAliases.run(w.d)
  end

  test "IO8 get_claim shows the phrasings the sweep generated and cached" do
    w = setup()
    id = active_claim(w, area: "building-solutions", text: @roof)

    ScriptedLlm.respond(w.env, fn req ->
      ids = req.prompt |> String.split("\n") |> Enum.map(&(&1 |> String.split(": ") |> hd()))

      %{
        "questions" =>
          Enum.map(ids, &%{"id" => &1, "question" => "Which membrane covers the deck?"})
      }
    end)

    assert {:ok, %{indexed: 1}} = IndexAliases.run(w.d, id)
    assert {:ok, claim} = GetClaim.run(w.d, "pedro", %{id: id})
    assert claim.questions == ["Which membrane covers the deck?"]

    assert %{version: 1, current: true, questions: ["Which membrane covers the deck?"]} =
             claim.alias_index
  end

  test "IO9 a claim the sweep has not processed reports no alias index" do
    w = setup()
    id = active_claim(w, area: "building-solutions", text: @roof)

    assert {:ok, claim} = GetClaim.run(w.d, "pedro", %{id: id})
    assert claim.alias_index == nil
  end
end
