defmodule Tejente.Knowledge.Test.Contracts.PathReadsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "DependencyGraph frontier" do
        test "MG6 gives the links of the types asked from some claims to claims, with the far end's area" do
          a = adapters()

          save_claims(a, [
            claim("a"),
            claim("b", area: "projects", visibility: "role:partner"),
            claim("c"),
            claim("d")
          ])

          add_edges(a, [
            dep("a", "b"),
            dep("a", "b", :uses),
            dep("a", "project:x", :uses),
            dep("c", "a", :applies),
            dep("project:x", "a", :uses),
            dep("d", "c")
          ])

          frontier = fn nodes, direction, types ->
            a.d.scope
            |> a.d.graph.frontier(nodes, direction, types)
            |> Enum.sort_by(&{&1.from, &1.to, &1.type})
          end

          partner = %{area: "projects", visibility: "role:partner"}
          internal = %{area: "regulations", visibility: "internal"}

          assert frontier.(["a", "d"], :up, nil) == [
                   Map.merge(dep("a", "b"), partner),
                   Map.merge(dep("a", "b", :uses), partner),
                   Map.merge(dep("d", "c"), internal)
                 ]

          assert frontier.(["a", "d"], :down, nil) == [
                   Map.merge(dep("c", "a", :applies), internal)
                 ]

          assert frontier.(["a"], :up, [:uses]) == [Map.merge(dep("a", "b", :uses), partner)]
          assert frontier.([], :up, nil) == []
        end
      end
    end
  end
end
