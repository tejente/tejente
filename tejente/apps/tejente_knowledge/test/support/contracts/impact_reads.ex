defmodule Tejente.Knowledge.Test.Contracts.ImpactReadsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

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
    end
  end
end
