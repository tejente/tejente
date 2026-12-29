defmodule Tejente.Knowledge.Test.Contracts.ListRowsContract do
  @moduledoc false

  defmacro __using__(_opts), do: [documents_and_works(), cases_pointers_and_counts()]

  defp documents_and_works do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      alias Tejente.Knowledge.Documents.Domain.DocumentRow
      alias Tejente.Knowledge.Shared.Domain.NotLoaded
      alias Tejente.Knowledge.Work.Domain.WorkRow

      describe "rows of documents and works" do
        defp row_version(n, fields \\ %{}),
          do:
            Map.merge(
              %{number: n, sha256: "s#{n}", name: "a.pdf", by: "marta", key: "web", at: day(n)},
              fields
            )

        defp by_id(rows), do: Enum.sort_by(rows, & &1.id)

        test "PF34 a row of each document that is not retired, with what was asked of it" do
          a = adapters()

          whole =
            document("d1",
              area: "projects",
              description: "The norm.",
              tags: ["norm"],
              share_with: [%{to: "pedro", until: day(3), outside?: true}],
              restricted: true,
              retain_until: day(9),
              versions: [row_version(1), row_version(2, %{key_id: "k1"})],
              downloads: [%{actor: "ana", version: 1, key: "web", at: day(3)}]
            )

          bare = document("d2")
          retired = document("d3", status: :retired)

          write(a, fn tx ->
            Enum.each([whole, bare, retired], &(:ok = a.d.documents.save(tx, &1)))
          end)

          for with <- [%{}, %{description: true}, %{downloads: true}] do
            assert a.d.documents.list_rows(a.d.scope, with) ==
                     Enum.map([whole, bare], &DocumentRow.of(&1, with))
          end

          assert [%{description: %NotLoaded{}, downloads: %NotLoaded{}}] =
                   a.d.documents.list_rows(a.d.scope, %{area: "projects"})

          assert a.d.documents.list_rows(other_scope(a), %{}) == []
          assert a.d.documents.count_active(a.d.scope, "regulations") == 1
          assert a.d.documents.count_active(a.d.scope, "projects") == 1
          assert a.d.documents.count_active(other_scope(a), "projects") == 0
        end

        test "PF34 rows of works by area, state and id, with their words only when asked" do
          a = adapters()

          whole =
            work("work_1",
              title: "Año",
              description: "Fachada",
              priority: :high,
              due_at: day(5),
              assignees: [%{id: "pedro", at: day(2), by: "marta"}],
              links: [%{type: :claim, id: "claim_1"}],
              phase: "Review",
              system: "extsys_1"
            )

          other = work("work_2", area: "projects", state: :done)
          write(a, fn tx -> Enum.each([whole, other], &(:ok = a.d.work.save(tx, &1))) end)

          for words? <- [false, true] do
            assert by_id(a.d.work.list_rows(a.d.scope, %{words?: words?})) ==
                     Enum.map([whole, other], &WorkRow.of(&1, words?))
          end

          rows = &(a.d.work.list_rows(a.d.scope, &1) |> by_id() |> ids())
          assert rows.(%{areas: ["projects"]}) == ["work_2"]
          assert rows.(%{states: [:open]}) == ["work_1"]
          assert rows.(%{ids: ["work_2", "work_9"]}) == ["work_2"]
          assert rows.(%{areas: []}) == []
          assert rows.(%{ids: []}) == []
          assert a.d.work.list_rows(other_scope(a), %{}) == []
        end
      end
    end
  end

  defp cases_pointers_and_counts do
    quote location: :keep do
      alias Tejente.Knowledge.Cases.Domain.{Case, CaseRow}
      alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerRow}

      describe "rows of cases and pointers" do
        defp row_case(id, fields \\ []) do
          struct!(
            Case,
            Keyword.merge(
              [
                id: id,
                area: "regulations",
                workflow_id: "workflow_1",
                version_id: "version_1",
                version: 1,
                name: "Case Ñ " <> id,
                author: "marta",
                created_at: day(1),
                updated_at: day(1)
              ],
              fields
            )
          )
        end

        defp row_pointer(id, fields \\ []) do
          struct!(
            Pointer,
            Keyword.merge(
              [
                id: id,
                area: "regulations",
                name: "Año " <> id,
                description: "Where",
                destination: "entity_1",
                proposer: "marta",
                created_at: day(1)
              ],
              fields
            )
          )
        end

        test "PF34 rows of cases by area and state, and the cases of a page by id" do
          a = adapters()
          first = row_case("case_1")
          second = row_case("case_2", area: "projects", state: :done)
          write(a, fn tx -> Enum.each([first, second], &(:ok = a.d.cases.save(tx, &1))) end)

          assert by_id(a.d.cases.list_rows(a.d.scope, %{})) ==
                   Enum.map([first, second], &CaseRow.of/1)

          assert ids(a.d.cases.list_rows(a.d.scope, %{areas: ["projects"]})) == ["case_2"]
          assert ids(a.d.cases.list_rows(a.d.scope, %{states: [:open]})) == ["case_1"]
          assert a.d.cases.list_rows(a.d.scope, %{areas: []}) == []
          assert a.d.cases.list_rows(other_scope(a), %{}) == []

          assert by_id(a.d.cases.get_many(a.d.scope, ["case_2", "case_1", "case_9"])) ==
                   [first, second]

          assert a.d.cases.get_many(a.d.scope, []) == []
          assert a.d.cases.get_many(other_scope(a), ["case_1"]) == []
        end

        test "PF34 rows of pointers by area and state, with their health" do
          a = adapters()

          first =
            row_pointer("pointer_1",
              state: :active,
              health: :broken,
              decided_at: day(2),
              last_verified_at: ~U[2026-12-03 10:00:00.000000Z]
            )

          second = row_pointer("pointer_2", area: "projects")
          write(a, fn tx -> Enum.each([first, second], &(:ok = a.d.pointers.save(tx, &1))) end)

          assert same_instants(by_id(a.d.pointers.list_rows(a.d.scope, %{}))) ==
                   same_instants(Enum.map([first, second], &PointerRow.of/1))

          assert ids(a.d.pointers.list_rows(a.d.scope, %{areas: ["projects"]})) == ["pointer_2"]
          assert ids(a.d.pointers.list_rows(a.d.scope, %{states: [:active]})) == ["pointer_1"]
          assert a.d.pointers.list_rows(a.d.scope, %{areas: []}) == []
          assert a.d.pointers.list_rows(other_scope(a), %{}) == []
        end

        test "PF37 gives the area of entities and counts the open disputes about the claims of one" do
          a = adapters()

          entity =
            struct!(Tejente.Knowledge.Entities.Domain.Entity,
              id: "entity_1",
              area: "projects",
              type: "system",
              kind: :system,
              name: "ERP",
              author: "marta",
              created_at: day(1)
            )

          write(a, fn tx ->
            :ok = a.d.entities.save(tx, entity)
            :ok = a.d.claims.save(tx, claim("claim_1"))
            :ok = a.d.claims.save(tx, claim("claim_2", area: "projects"))
            :ok = a.d.disputes.save(tx, dispute("dispute_1"))
            :ok = a.d.disputes.save(tx, dispute("dispute_2", open: false))
            :ok = a.d.disputes.save(tx, dispute("dispute_3", claim: "claim_2"))
            :ok = a.d.disputes.save(tx, dispute("dispute_4", claim: "claim_9"))
          end)

          assert a.d.entities.areas_of(a.d.scope, ["entity_1", "entity_9"]) ==
                   %{"entity_1" => "projects"}

          assert a.d.entities.areas_of(a.d.scope, []) == %{}
          assert a.d.entities.areas_of(other_scope(a), ["entity_1"]) == %{}
          assert a.d.disputes.count_open_in(a.d.scope, "regulations") == 1
          assert a.d.disputes.count_open_in(a.d.scope, "projects") == 1
          assert a.d.disputes.count_open_in(other_scope(a), "projects") == 0
        end
      end
    end
  end
end
