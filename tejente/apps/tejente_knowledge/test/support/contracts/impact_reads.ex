defmodule Tejente.Knowledge.Test.Contracts.ImpactReadsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "DependencyGraph reach" do
        test "MG12 reaches what the walk down reaches, as ids only" do
          a = adapters()

          add_edges(a, [
            dep("a", "root"),
            dep("b", "root", :uses),
            dep("c", "a"),
            dep("project:x", "a", :applies),
            dep("root", "c")
          ])

          reach = fn types, depth ->
            a.d.scope |> a.d.graph.reach("root", types, depth) |> Enum.sort()
          end

          assert reach.(nil, 10) == ["a", "b", "c", "project:x"]
          assert reach.([:depends_on, :uses], 10) == ["a", "b", "c"]
          assert reach.(nil, 1) == ["a", "b"]
        end
      end

      describe "DependencyGraph area_link_counts" do
        test "MG1 counts the links between areas by the area and visibility of both ends" do
          a = adapters()

          save_claims(a, [
            claim("a"),
            claim("b", area: "projects", visibility: "role:partner"),
            claim("c", area: "building"),
            claim("d", visibility: "public"),
            claim("e", area: "projects", visibility: "role:partner")
          ])

          # two links from b to a count twice; a-d stays in one area; an external node is no claim
          add_edges(a, [
            dep("b", "a"),
            dep("b", "a", :uses),
            dep("e", "a", :translates),
            dep("c", "a", :uses),
            dep("c", "d", :applies),
            dep("a", "d"),
            dep("project:x", "a", :uses),
            dep("a", "project:y")
          ])

          pair = fn from, from_visibility, to, to_visibility, count ->
            %{
              from_area: from,
              from_visibility: from_visibility,
              to_area: to,
              to_visibility: to_visibility,
              count: count
            }
          end

          assert a.d.graph.area_link_counts(a.d.scope, nil) == [
                   pair.("building", "internal", "regulations", "internal", 1),
                   pair.("building", "internal", "regulations", "public", 1),
                   pair.("projects", "role:partner", "regulations", "internal", 3)
                 ]

          assert a.d.graph.area_link_counts(a.d.scope, [:applies, :translates]) == [
                   pair.("building", "internal", "regulations", "public", 1),
                   pair.("projects", "role:partner", "regulations", "internal", 1)
                 ]
        end
      end

      describe "ClaimStore count_by_area" do
        test "MG12 counts the claims of each area in each of the states asked for" do
          a = adapters()

          save_claims(a, [
            claim("a"),
            claim("b"),
            claim("c", state: :suspect),
            claim("d", state: :archived),
            claim("e", area: "projects", visibility: "role:partner")
          ])

          assert a.d.claims.count_by_area(a.d.scope, [:active, :suspect]) == [
                   %{area: "projects", state: :active, count: 1},
                   %{area: "regulations", state: :active, count: 2},
                   %{area: "regulations", state: :suspect, count: 1}
                 ]
        end
      end

      describe "ClaimStore count_by_access" do
        test "MG12 counts claims by area, visibility and owner, and nothing else" do
          a = adapters()

          save_claims(a, [
            claim("a", area: "ops", owner: "ana", visibility: "internal"),
            claim("b", area: "ops", owner: "ana", visibility: "internal"),
            claim("c", area: "legal", owner: "luis", visibility: "public")
          ])

          assert a.d.scope
                 |> a.d.claims.count_by_access(["a", "b", "c", "project:x"])
                 |> Enum.sort_by(& &1.area) == [
                   %{area: "legal", visibility: "public", owner: "luis", count: 1},
                   %{area: "ops", visibility: "internal", owner: "ana", count: 2}
                 ]

          assert a.d.claims.count_by_access(a.d.scope, []) == []
        end
      end
    end
  end
end
