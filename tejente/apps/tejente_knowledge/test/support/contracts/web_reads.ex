defmodule Tejente.Knowledge.Test.Contracts.WebReadsContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "ClaimStore facets" do
        test "MG5 reads the area and visibility of the claims among some nodes" do
          a = adapters()

          save_claims(a, [
            claim("a"),
            claim("b", area: "projects", visibility: "role:partner")
          ])

          assert Enum.sort_by(a.d.claims.facets(a.d.scope, ["b", "project:x", "a"]), & &1.id) ==
                   [
                     %{id: "a", area: "regulations", visibility: "internal"},
                     %{id: "b", area: "projects", visibility: "role:partner"}
                   ]

          assert a.d.claims.facets(a.d.scope, []) == []
        end
      end

      describe "DependencyGraph walk order" do
        test "ST1 orders a level by the node it comes from, then by the age of the link" do
          a = adapters()

          # b's dependents are linked before a's, and a is walked before b
          add_edges(a, [
            dep("a", "root"),
            dep("b", "root"),
            dep("from-b", "b"),
            dep("from-a", "a"),
            dep("b", "a", :uses),
            dep("also-a", "a")
          ])

          assert Enum.map(walk(a, "root", :down, 5), &{&1.node, &1.depth}) ==
                   [{"a", 1}, {"b", 1}, {"from-a", 2}, {"also-a", 2}, {"from-b", 2}]

          assert Enum.map(walk(a, "a", :both, 1), & &1.node) == ["root", "from-a", "b", "also-a"]
        end
      end

      describe "DependencyGraph in_degrees" do
        test "MG5 counts each node's dependents by the area and visibility of the dependent" do
          a = adapters()

          save_claims(a, [
            claim("a"),
            claim("b"),
            claim("c", area: "projects", visibility: "role:partner"),
            claim("d"),
            claim("e", visibility: "public")
          ])

          # two links from b count once; external nodes are not claims; e has no dependents
          add_edges(a, [
            dep("b", "a"),
            dep("b", "a", :uses),
            dep("c", "a"),
            dep("d", "a", :applies),
            dep("project:x", "a", :uses),
            dep("d", "b")
          ])

          assert a.d.graph.in_degrees(a.d.scope, ["a", "b", "e"]) == %{
                   "a" => [
                     %{area: "projects", visibility: "role:partner", count: 1},
                     %{area: "regulations", visibility: "internal", count: 2}
                   ],
                   "b" => [%{area: "regulations", visibility: "internal", count: 1}]
                 }

          assert a.d.graph.in_degrees(a.d.scope, []) == %{}
        end
      end

      describe "ImportJobStore all" do
        test "WB10 PG4 lists every job of any status, newest first" do
          a = adapters()

          write(a, fn tx ->
            for {id, status} <- [{"i1", :done}, {"i2", :failed}, {"i3", :pending}],
                do: :ok = a.d.imports.save(tx, job(id, status))
          end)

          assert ids(a.d.imports.all(a.d.scope)) == ["i3", "i2", "i1"]
        end
      end

      describe "SubscriptionStore remove_for_recipient" do
        test "MB3 removes every subscription of one recipient and counts them" do
          a = adapters()

          write(a, fn tx ->
            for {id, who} <- [{"s1", "ana"}, {"s2", "ana"}, {"s3", "luis"}],
                do:
                  :ok =
                    a.d.subscriptions.save(
                      tx,
                      %Tejente.Knowledge.Subscriptions.Domain.Subscription{
                        id: id,
                        recipient: who,
                        target: %{claim: "c-" <> id},
                        until: day(25)
                      }
                    )
          end)

          removed = write(a, fn tx -> a.d.subscriptions.remove_for_recipient(tx, "ana") end)
          assert removed == 2
          assert a.d.subscriptions.get(a.d.scope, "s1") == nil
          assert %{id: "s3"} = a.d.subscriptions.get(a.d.scope, "s3")
        end
      end

      describe "SubscriptionStore for_recipient" do
        test "ST1 lists the subscriptions of one recipient, oldest first" do
          a = adapters()

          save_subs(a, [
            sub("s1", %{claim: "claim_1"}),
            sub("s2", %{area: "regulations"}, recipient: "marta"),
            sub("s3", %{area: "projects"})
          ])

          s = a.d.subscriptions
          assert ids(s.for_recipient(a.d.scope, "pedro")) == ["s1", "s3"]
          assert ids(s.for_recipient(a.d.scope, "marta")) == ["s2"]
          assert s.for_recipient(a.d.scope, "nobody") == []
        end
      end
    end
  end
end
