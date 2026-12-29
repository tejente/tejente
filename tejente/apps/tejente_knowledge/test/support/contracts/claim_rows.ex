defmodule Tejente.Knowledge.Test.Contracts.ClaimRowsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      alias Tejente.Knowledge.Claims.Domain.ClaimRow

      describe "claim rows" do
        defp rowed do
          [
            claim("claim_1", tags: ["obra"], valid_until: day(20), valid_from: day(2)),
            claim("claim_2", area: "projects", state: :proposed, about: "claim_1", tags: nil),
            claim("claim_3",
              type: :rule,
              author: "marta",
              tags: ["Petición", "obra"],
              visibility: "role:partner",
              context: [],
              valid_from: nil
            ),
            claim("claim_4", state: :expired, valid_until: day(9), kind: :change),
            claim("claim_5",
              state: :proposed,
              kind: :move,
              about: "claim_3",
              import: %{job: "job_1", ref: "a"},
              author: nil
            ),
            claim("claim_6", state: :proposed, area: "projects", import: %{job: "job_2"})
          ]
        end

        test "PF31 a row of each claim holds what the claim holds, in the order of first save" do
          a = adapters()
          claims = rowed()
          save_claims(a, claims)
          save_claims(a, [hd(claims)])

          for words? <- [false, true] do
            assert a.d.claims.list_rows(a.d.scope, %{words?: words?}) ==
                     Enum.map(claims, &ClaimRow.of(&1, words?))
          end

          assert a.d.claims.list_rows(a.d.scope, %{}) == Enum.map(claims, &ClaimRow.of(&1, false))
          assert a.d.claims.list_rows(other_scope(a), %{}) == []
        end

        test "PF31 rows are picked by areas, states, type, author, tag and dates" do
          a = adapters()
          save_claims(a, rowed())
          rows = &ids(a.d.claims.list_rows(a.d.scope, &1))

          assert rows.(%{areas: ["projects"]}) == ["claim_2", "claim_6"]
          assert rows.(%{areas: []}) == []
          assert rows.(%{areas: [], keep: "claim_1"}) == []
          assert rows.(%{states: [:expired]}) == ["claim_4"]
          assert rows.(%{claim_type: :rule}) == ["claim_3"]
          assert rows.(%{author: "marta"}) == ["claim_3"]
          assert rows.(%{author: "mar"}) == []
          assert rows.(%{tag: "obra"}) == ["claim_1", "claim_3"]
          assert rows.(%{tag: "Petición"}) == ["claim_3"]
          assert rows.(%{tag: "peticion"}) == []
          assert rows.(%{tag: "ob\0ra", author: "x\0"}) == []

          assert rows.(%{ends: :never}) == ["claim_2", "claim_3", "claim_5", "claim_6"]
          assert rows.(%{ends: {:ended, day(9)}}) == ["claim_4"]
          assert rows.(%{ends: {:ended, day(21)}}) == ["claim_1", "claim_4"]
          assert rows.(%{ends: {:within, day(9), day(20)}}) == ["claim_1", "claim_4"]
          assert rows.(%{ends: {:within, day(10), day(19)}}) == []

          assert rows.(%{from: day(2)}) == ["claim_1"]
          assert rows.(%{until: day(1)}) == ["claim_2", "claim_4", "claim_5", "claim_6"]
          assert rows.(%{from: day(2), until: day(2)}) == ["claim_1"]
        end

        test "PF31 the claim kept comes also when filtered out, only from the areas asked" do
          a = adapters()
          save_claims(a, rowed())
          rows = &ids(a.d.claims.list_rows(a.d.scope, &1))

          assert rows.(%{states: [:expired], keep: "claim_2"}) == ["claim_2", "claim_4"]

          assert rows.(%{states: [:expired], keep: "claim_2", areas: ["regulations"]}) ==
                   ["claim_4"]

          assert rows.(%{states: [:expired], keep: "claim_9"}) == ["claim_4"]
        end

        test "PF32 lists the proposals about one claim and those of one import" do
          a = adapters()
          save_claims(a, rowed())
          list = &ids(a.d.claims.list(a.d.scope, &1))

          assert list.(%{about: "claim_1"}) == ["claim_2"]

          assert list.(%{about: "claim_3", states: [:proposed], area: "regulations"}) ==
                   ["claim_5"]

          assert list.(%{about: "claim_9"}) == []
          assert list.(%{import: "job_1"}) == ["claim_5"]
          assert list.(%{import: "job_2", states: [:proposed]}) == ["claim_6"]
          assert list.(%{import: "job_9"}) == []
        end
      end
    end
  end
end
