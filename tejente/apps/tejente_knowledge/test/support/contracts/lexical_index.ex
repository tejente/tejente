defmodule Tejente.Knowledge.Test.Contracts.LexicalIndexContract do
  @moduledoc false

  defmacro __using__(_opts) do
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
      alias Tejente.Knowledge.Subscriptions.Application.{ListAreas, PurgeSubscriptions, Subscribe}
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

      # ───────────────────────── scenarios ─────────────────────────
    end
  end
end
