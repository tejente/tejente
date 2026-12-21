defmodule Tejente.Knowledge.Test.Contracts.LexicalIndexContract do
  @moduledoc false

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims, Propose}
        alias Tejente.Knowledge.Disputes.Application.{Dispute, EscalateDisputes}
        alias Tejente.Knowledge.Gaps.Application.ReportGap
        alias Tejente.Knowledge.Graph.Application.Link
        alias Tejente.Knowledge.History.Application.{History, Trace}
        alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
        alias Tejente.Knowledge.Search.Application.{CheckEmbeddingModel, Explore, Search}
        alias Tejente.Knowledge.Shared.Domain.{DomainError, SuspicionCause, TargetKind}

        alias Tejente.Knowledge.Subscriptions.Application.{
          ListAreas,
          PurgeSubscriptions,
          Subscribe
        }

        alias Tejente.Knowledge.Test.Contracts.Scenario
        alias Tejente.Knowledge.Test.InMemory.ScriptedLlm

        describe "LexicalIndex" do
          test "NL1 counts the claims with an alias by area and visibility, without the marked ones" do
            a = adapters()

            save_claims(a, [
              claim("a", visibility: "internal"),
              claim("b", visibility: "role:director", state: :suspect),
              claim("c", visibility: "role:director")
            ])

            alias_row(a, "a#q1", "a")
            alias_row(a, "a#src", "a")
            alias_row(a, "b#q1", "b")
            alias_row(a, "c#none", "c")

            assert a.d.lexical.claims_with_aliases(a.d.scope, ["regulations"]) == [
                     %{area: "regulations", visibility: "internal", count: 1},
                     %{area: "regulations", visibility: "role:director", count: 1}
                   ]

            assert a.d.lexical.claims_with_aliases(a.d.scope, []) == []
          end

          test "ST4 matches whole words of the query, ranking by how many" do
            a = lexical_index(adapters())
            hits = a.d.lexical.search(a.d.scope, "lana en zona B", 5, %{})
            assert ids(hits) == ["norm", "wool"]
            assert Enum.map(hits, & &1.score) == [3, 1]
            assert a.d.lexical.search(a.d.scope, "ventil", 5, %{}) == []
          end

          test "ST4 ignores case, accents and punctuation" do
            a = lexical_index(adapters())
            assert ids(a.d.lexical.search(a.d.scope, "MAXIMA", 5, %{})) == ["norm"]
            assert ids(a.d.lexical.search(a.d.scope, "db he 0,41?", 5, %{})) == ["norm"]
            assert a.d.lexical.search(a.d.scope, "!?", 5, %{}) == []
          end

          test "ST4 filters, replaces, removes and cuts at k" do
            a = lexical_index(adapters())
            search = &a.d.lexical.search(a.d.scope, &1, &2, &3)

            assert ids(search.("lana zona", 5, %{areas: ["regulations"]})) == ["norm"]
            assert search.("zona", 5, %{kinds: [:note]}) == []
            assert length(search.("lana zona", 1, %{})) == 1

            write(a, fn tx ->
              :ok =
                a.d.lexical.upsert(tx, "wool", "Cubierta de EPDM.", %{
                  area: "building-solutions",
                  kind: :claim
                })

              :ok = a.d.lexical.remove(tx, "norm")
            end)

            assert search.("lana zona", 5, %{}) == []
            assert ids(search.("epdm", 5, %{})) == ["wool"]
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "LexicalIndex rows of a claim" do
          test "CT6 lists the phrasings of a claim by row id, without the excerpt and the marker" do
            a = adapters()

            write(a, fn tx ->
              for {id, claim, origin} <- [
                    {"c2", "c2", :text},
                    {"c2#q2", "c2", :alias},
                    {"c2#q10", "c2", :alias},
                    {"c2#src", "c2", :alias},
                    {"c2#none", "c2", :alias},
                    {"c2#q1", "c2", :alias},
                    {"c10#q1", "c10", :alias}
                  ] do
                meta = %{area: "regulations", kind: :claim, claim_id: claim, origin: origin}
                :ok = a.d.lexical.upsert(tx, id, "words of #{id}", meta)
              end

              meta = %{area: "regulations", claim_id: "c2", origin: :alias}
              :ok = a.d.lexical.upsert(tx, "c2#q2", "replaced", meta)
            end)

            assert a.d.lexical.alias_questions(a.d.scope, "c2") == [
                     "words of c2#q1",
                     "words of c2#q10",
                     "replaced"
                   ]

            assert a.d.lexical.alias_questions(a.d.scope, "nope") == []

            # the search breaks a tie between claims by the row first saved
            assert a.d.lexical.search(a.d.scope, "words", 5, %{origins: [:text, :alias]}) |> ids() ==
                     ~w(c2 c10)
          end

          test "CT6 gives the version the phrasings of a claim were indexed for, a marker included" do
            a = adapters()
            version = &a.d.lexical.alias_version(a.d.scope, &1)

            write(a, fn tx ->
              :ok =
                a.d.lexical.upsert(tx, "c1", "w", %{claim_id: "c1", origin: :text, version: 1})

              :ok =
                a.d.lexical.upsert(tx, "c2#none", "", %{
                  claim_id: "c2",
                  origin: :alias,
                  version: 3
                })
            end)

            assert version.("c1") == nil
            assert version.("c2") == 3
            assert version.("nope") == nil
          end

          test "CT6 removes the alias rows of one claim and keeps its own wording" do
            a = claim_rows(adapters(), :lexical)

            write(a, &(:ok = a.d.lexical.remove_aliases(&1, "c2")))

            search = &(a.d.lexical.search(a.d.scope, &1, 5, %{origins: [&2]}) |> ids())
            assert search.("wool", :text) == ~w(c2 c10)
            assert search.("wool", :alias) == ~w(c10)
            assert a.d.lexical.alias_questions(a.d.scope, "c2") == []
            assert a.d.lexical.alias_version(a.d.scope, "c2") == nil
            assert a.d.lexical.alias_version(a.d.scope, "c10") == 1
          end

          test "CT6 moves every row of one claim to its new area and version" do
            a = claim_rows(adapters(), :lexical)

            write(a, &(:ok = a.d.lexical.set_area(&1, "c2", "projects", 2)))

            in_area = fn area, origin ->
              filter = %{areas: [area], origins: [origin]}
              a.d.lexical.search(a.d.scope, "wool", 10, filter) |> ids()
            end

            assert in_area.("projects", :text) == ~w(c2)
            assert in_area.("projects", :alias) == ~w(c2)
            assert in_area.("regulations", :text) == ~w(c10)
            assert in_area.("regulations", :alias) == ~w(c10)
            assert a.d.lexical.alias_version(a.d.scope, "c2") == 2
            assert a.d.lexical.alias_version(a.d.scope, "c10") == 1
          end

          test "CT6 discards what a failed transaction did, and keeps each network apart" do
            a = claim_rows(adapters(), :lexical)
            b = %{a | d: %{a.d | scope: other_scope(a)}}

            untouched = fn ->
              assert a.d.lexical.alias_version(a.d.scope, "c2") == 1
              assert length(a.d.lexical.alias_questions(a.d.scope, "c2")) == 2
              assert a.d.lexical.search(a.d.scope, "wool", 5, %{areas: ["projects"]}) == []
            end

            assert_raise RuntimeError, "boom", fn ->
              write(a, fn tx ->
                :ok = a.d.lexical.set_area(tx, "c2", "projects", 2)
                :ok = a.d.lexical.remove_aliases(tx, "c2")
                raise "boom"
              end)
            end

            untouched.()
            assert a.d.lexical.alias_version(b.d.scope, "c2") == nil
            assert a.d.lexical.alias_questions(b.d.scope, "c2") == []

            claim_rows(b, :lexical)

            write(b, fn tx ->
              :ok = a.d.lexical.set_area(tx, "c2", "projects", 2)
              :ok = a.d.lexical.remove_aliases(tx, "c2")
            end)

            untouched.()
          end
        end

        # ───────────────────────── scenarios ─────────────────────────
      end
    ]
  end
end
