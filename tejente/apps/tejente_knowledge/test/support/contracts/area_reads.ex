defmodule Tejente.Knowledge.Test.Contracts.AreaReadsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "ClaimStore count_by_group" do
        test "MG3 counts the claims of the areas by area, tag and visibility, with their states" do
          a = adapters()

          save_claims(a, [
            claim("a", tags: ["roof", "walls"]),
            claim("b", tags: ["roof"], state: :suspect),
            claim("c", tags: ["roof"], visibility: "role:partner"),
            claim("d", tags: []),
            claim("e", state: :archived),
            claim("f", area: "projects", tags: ["roof", "roof"]),
            claim("g", area: "building", tags: ["roof"])
          ])

          row = fn area, tag, visibility, states ->
            %{
              area: area,
              tag: tag,
              visibility: visibility,
              count: states |> Map.values() |> Enum.sum(),
              counts_by_state: states
            }
          end

          assert a.d.claims.count_by_group(a.d.scope, ["regulations", "projects"], :tag) == [
                   row.("projects", "roof", "internal", %{active: 1}),
                   row.("regulations", nil, "internal", %{active: 1, archived: 1}),
                   row.("regulations", "roof", "internal", %{active: 1, suspect: 1}),
                   row.("regulations", "roof", "role:partner", %{active: 1}),
                   row.("regulations", "walls", "internal", %{active: 1})
                 ]

          assert a.d.claims.count_by_group(a.d.scope, ["regulations"], :area) == [
                   row.("regulations", nil, "internal", %{active: 2, suspect: 1, archived: 1}),
                   row.("regulations", nil, "role:partner", %{active: 1})
                 ]

          assert a.d.claims.count_by_group(a.d.scope, [], :tag) == []
        end
      end

      describe "ClaimStore members" do
        test "MG4 lists the claims of the areas in a tag or without one, with what decides who sees them" do
          a = adapters()

          save_claims(a, [
            claim("a", tags: ["roof", "walls"]),
            claim("b", tags: ["roof"], state: :suspect, visibility: "role:partner"),
            claim("c", tags: []),
            claim("d"),
            claim("e", tags: ["roof"], state: :archived),
            claim("f", area: "projects", tags: ["roof"]),
            claim("g", area: "building", tags: ["roof"])
          ])

          members = fn areas, tag ->
            a.d.claims.members(a.d.scope, areas, tag, [:active, :suspect])
          end

          assert members.(["regulations", "projects"], "roof") == [
                   %{id: "a", area: "regulations", visibility: "internal", state: :active},
                   %{id: "b", area: "regulations", visibility: "role:partner", state: :suspect},
                   %{id: "f", area: "projects", visibility: "internal", state: :active}
                 ]

          assert Enum.map(members.(["regulations"], nil), & &1.id) == ["c", "d"]
          assert Enum.map(members.(["regulations"], :any), & &1.id) == ["a", "b", "c", "d"]
          assert members.([], :any) == []
        end
      end

      describe "DependencyGraph group_link_counts" do
        test "MG3 counts the links of the areas' claims by the group of both ends" do
          a = adapters()

          save_claims(a, [
            claim("a", tags: ["roof"]),
            claim("b", tags: ["walls", "roof"]),
            claim("c", tags: ["walls"], visibility: "role:partner"),
            claim("d"),
            claim("p", area: "projects", tags: ["roof"]),
            claim("q", area: "building")
          ])

          add_edges(a, [
            # within one tag, so no line: only b's other tag counts
            dep("b", "a"),
            dep("c", "a"),
            dep("c", "a", :uses),
            dep("d", "c"),
            # out of and into the area, and between two areas outside it
            dep("a", "p"),
            dep("q", "b", :applies),
            dep("q", "p"),
            dep("project:x", "a", :uses),
            dep("a", "project:y")
          ])

          link = fn from, to, count ->
            {from_area, from_tag, from_visibility} = from
            {to_area, to_tag, to_visibility} = to

            %{
              from_area: from_area,
              from_tag: from_tag,
              from_visibility: from_visibility,
              to_area: to_area,
              to_tag: to_tag,
              to_visibility: to_visibility,
              count: count
            }
          end

          open = fn area, tag -> {area, tag, "internal"} end
          partner = {"regulations", "walls", "role:partner"}

          assert a.d.graph.group_link_counts(a.d.scope, ["regulations"], :tag) == [
                   link.(open.("building", nil), open.("regulations", "roof"), 1),
                   link.(open.("building", nil), open.("regulations", "walls"), 1),
                   link.(open.("regulations", nil), partner, 1),
                   link.(open.("regulations", "roof"), open.("projects", nil), 1),
                   link.(open.("regulations", "walls"), open.("regulations", "roof"), 1),
                   link.(partner, open.("regulations", "roof"), 2)
                 ]

          # by area, the links within an area are nobody's line
          assert a.d.graph.group_link_counts(a.d.scope, ["regulations"], :area) == [
                   link.(open.("building", nil), open.("regulations", nil), 1),
                   link.(open.("regulations", nil), open.("projects", nil), 1)
                 ]

          # a link between two of the areas is counted once
          both = ["regulations", "projects"]

          for by <- [:tag, :area] do
            rows = a.d.graph.group_link_counts(a.d.scope, both, by)

            between =
              Enum.filter(rows, &({&1.from_area, &1.to_area} == {"regulations", "projects"}))

            assert Enum.sum_by(between, & &1.count) == 1
          end

          assert a.d.graph.group_link_counts(a.d.scope, [], :area) == []
        end
      end
    end
  end
end
