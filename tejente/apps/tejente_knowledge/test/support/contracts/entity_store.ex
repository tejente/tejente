defmodule Tejente.Knowledge.Test.Contracts.EntityStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "EntityStore entities" do
          test "CT6 gives back the entity it was given, whole, and nil for one it does not hold" do
            a = adapters()

            rich =
              entity("e1",
                kind: :system,
                external_id: "X-1",
                responsible: "ana",
                webhook_url: "https://example.test/hook",
                trusted: true,
                aliases: ["Other name"],
                updated_at: day(3),
                history: [%{at: day(3), by: "marta", kind: :updated, detail: "d", reason: "r"}]
              )

            write(a, &(:ok = a.d.entities.save(&1, rich)))

            assert same_instants(a.d.entities.get(a.d.scope, "e1")) == same_instants(rich)
            assert a.d.entities.get(a.d.scope, "nope") == nil
          end

          test "CT6 lists and names the entities in creation order, keeping a replaced one in place" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.entities.save(tx, entity("e3", aliases: ["shared"]))
              :ok = a.d.entities.save(tx, entity("e1", type: "system", aliases: ["shared"]))
              :ok = a.d.entities.save(tx, entity("e4", area: "building", aliases: ["shared"]))
              :ok = a.d.entities.save(tx, entity("e2", external_id: "CLI-9"))
            end)

            write(a, fn tx ->
              :ok = a.d.entities.save(tx, entity("e3", name: "New Name", aliases: ["shared"]))
            end)

            s = a.d.entities
            list = &(s.list(a.d.scope, &1) |> ids())
            assert list.(%{}) == ~w(e3 e1 e4 e2)
            assert list.(%{areas: nil, type: nil}) == ~w(e3 e1 e4 e2)
            assert list.(%{areas: ["projects"]}) == ~w(e3 e1 e2)
            assert list.(%{type: "client"}) == ~w(e3 e4 e2)
            assert list.(%{areas: ["projects"], type: "system"}) == ~w(e1)
            assert list.(%{areas: []}) == []
            assert s.get(a.d.scope, "e3").name == "New Name"

            named = &(s.find_by_names(a.d.scope, &1) |> ids())
            assert named.(["shared"]) == ~w(e3 e1 e4)
            assert named.(["cli 9", "name e4", "new name"]) == ~w(e3 e4 e2)
            # the name replaced calls nobody, and the keys are not a pattern
            assert named.(["name e3"]) == []
            assert named.(["shar"]) == []
            assert named.([]) == []
          end

          test "CT6 finds one entity by area, type and identifier, and counts those of a type" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.entities.save(tx, entity("e1", external_id: "X-1"))
              :ok = a.d.entities.save(tx, entity("e2", external_id: "X-1", type: "system"))
              :ok = a.d.entities.save(tx, entity("e3", external_id: "X-1", area: "building"))
              :ok = a.d.entities.save(tx, entity("e4", merged_into: "e1", merged_at: day(2)))
              :ok = a.d.entities.save(tx, entity("e5"))
            end)

            s = a.d.entities
            assert s.find_by_external_id(a.d.scope, "projects", "client", "X-1").id == "e1"
            assert s.find_by_external_id(a.d.scope, "projects", "system", "X-1").id == "e2"
            assert s.find_by_external_id(a.d.scope, "building", "client", "X-1").id == "e3"
            assert s.find_by_external_id(a.d.scope, "projects", "client", "x-1") == nil
            assert s.find_by_external_id(a.d.scope, "projects", "client", nil) == nil
            # a redirection of a merged entity counts in its type, and is called nothing
            assert s.count_of_type(a.d.scope, "projects", "client") == 3
            assert s.count_of_type(a.d.scope, "building", "client") == 1
            assert s.count_of_type(a.d.scope, "projects", "nope") == 0
            assert s.find_by_names(a.d.scope, ["name e4"]) == []
          end

          test "CT6 holds one entity of each identifier in an area and type, and discards a refused write" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.entities.save(tx, entity("e1", external_id: "X-1"))
              :ok = a.d.entities.save(tx, entity("e2"))
              :ok = a.d.entities.save(tx, entity("e3"))
            end)

            assert_refused(a, "entities_external_id", fn tx ->
              :ok = a.d.entities.save(tx, entity("e4", external_id: "X-2"))
              :ok = a.d.entities.save(tx, entity("e5", external_id: "X-1"))
            end)

            assert a.d.entities.list(a.d.scope, %{}) |> ids() == ~w(e1 e2 e3)
            write(a, &(:ok = a.d.entities.save(&1, entity("e1", external_id: "X-1"))))
          end

          test "CT6 counts the entities that are no redirection by area and type, sorted by both" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.entities.save(tx, entity("e1", type: "t2"))
              :ok = a.d.entities.save(tx, entity("e2", type: "t10"))
              :ok = a.d.entities.save(tx, entity("e3", type: "t2"))
              :ok = a.d.entities.save(tx, entity("e4", area: "building", type: "t2"))
              :ok = a.d.entities.save(tx, entity("e5", type: "t1", merged_into: "e1"))
            end)

            row = &%{area: &1, type: &2, count: &3}

            assert a.d.entities.counts(a.d.scope, nil) == [
                     row.("building", "t2", 1),
                     row.("projects", "t10", 1),
                     row.("projects", "t2", 2)
                   ]

            assert a.d.entities.counts(a.d.scope, ["building"]) == [row.("building", "t2", 1)]
            assert a.d.entities.counts(a.d.scope, []) == []
          end

          test "CT6 deletes an entity with its names and leaves its links and type" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.entities.save(tx, entity("e1", aliases: ["gone"]))
              :ok = a.d.entities.save(tx, entity("e2"))
              :ok = a.d.entities.save_type(tx, entity_type("client"))
              :added = a.d.entities.add_link(tx, "e1", :claim, "c1")
            end)

            write(a, &(:ok = a.d.entities.delete(&1, "e1")))

            assert a.d.entities.get(a.d.scope, "e1") == nil
            assert a.d.entities.find_by_names(a.d.scope, ["gone"]) == []
            assert a.d.entities.list(a.d.scope, %{}) |> ids() == ~w(e2)
            assert a.d.entities.links(a.d.scope, "e1") == [%{type: :claim, target_id: "c1"}]
            assert a.d.entities.get_type(a.d.scope, "projects", "client").name == "client"
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "EntityStore links, types and tombstones" do
          test "CT6 adds a link once, lists in the order added and removes one or all" do
            a = adapters()
            s = a.d.entities

            write(a, fn tx ->
              assert s.add_link(tx, "e1", :work, "w2") == :added
              assert s.add_link(tx, "e1", :claim, "c1") == :added
              assert s.add_link(tx, "e1", :gap, "g3") == :added
              assert s.add_link(tx, "e1", :work, "w2") == :exists
              assert s.add_link(tx, "e3", :claim, "c1") == :added
              assert s.add_link(tx, "e2", :claim, "c1") == :added
              assert s.add_link(tx, "e2", :work, "w1") == :added
            end)

            link = &%{type: &1, target_id: &2}

            assert s.links(a.d.scope, "e1") == [
                     link.(:work, "w2"),
                     link.(:claim, "c1"),
                     link.(:gap, "g3")
                   ]

            assert s.entities_of(a.d.scope, :claim, "c1") == ~w(e1 e3 e2)
            assert s.entities_of(a.d.scope, :work, "c1") == []

            write(a, fn tx ->
              assert s.remove_link(tx, "e1", :claim, "c1") == :removed
              assert s.remove_link(tx, "e1", :claim, "c1") == :missing
              assert s.remove_link(tx, "e1", :work, "c1") == :missing
              assert s.add_link(tx, "e1", :claim, "c1") == :added
              assert s.remove_links(tx, "e2") == :ok
            end)

            assert s.links(a.d.scope, "e1") == [
                     link.(:work, "w2"),
                     link.(:gap, "g3"),
                     link.(:claim, "c1")
                   ]

            assert s.entities_of(a.d.scope, :claim, "c1") == ~w(e3 e1)
            assert s.links(a.d.scope, "e2") == []
            assert s.links(a.d.scope, "nope") == []
          end

          test "CT6 keeps a type by the folded name, lists in declaration order and removes it" do
            a = adapters()
            s = a.d.entities
            rich = entity_type("Sistema Público", kind: :system, description: "d")

            write(a, fn tx ->
              :ok = s.save_type(tx, entity_type("t2"))
              :ok = s.save_type(tx, rich)
              :ok = s.save_type(tx, entity_type("t10", area: "building"))
              :ok = s.save_type(tx, entity_type("t1"))
            end)

            write(a, &(:ok = s.save_type(&1, entity_type("T2", description: "new"))))

            assert same_instants(s.get_type(a.d.scope, "projects", " sistema publico ")) ==
                     same_instants(rich)

            assert s.get_type(a.d.scope, "building", "t2") == nil
            names = &(s.list_types(a.d.scope, &1) |> Enum.map(fn t -> t.name end))
            assert names.(%{}) == ["T2", "Sistema Público", "t10", "t1"]
            assert names.(%{areas: nil}) == ["T2", "Sistema Público", "t10", "t1"]
            assert names.(%{areas: ["projects"]}) == ["T2", "Sistema Público", "t1"]
            assert names.(%{areas: []}) == []

            write(a, &(:ok = s.delete_type(&1, "projects", "SISTEMA PUBLICO")))
            assert s.get_type(a.d.scope, "projects", "Sistema Público") == nil
            assert names.(%{}) == ["T2", "t10", "t1"]
          end

          test "CT6 stores a tombstone once and lists them in deletion order" do
            a = adapters()
            s = a.d.entities
            rich = tombstone("e3", deleted: %{claims: 1}, unlinked: %{works: 2})

            write(a, fn tx ->
              :ok = s.save_tombstone(tx, rich)
              :ok = s.save_tombstone(tx, tombstone("e1", area: "building"))
              :ok = s.save_tombstone(tx, tombstone("e2"))
            end)

            write(a, &(:ok = s.save_tombstone(&1, tombstone("e3", reason: "changed"))))

            assert same_instants(s.get_tombstone(a.d.scope, "e3")) == same_instants(rich)
            assert s.get_tombstone(a.d.scope, "nope") == nil
            assert s.list_tombstones(a.d.scope, nil) |> ids() == ~w(e3 e1 e2)
            assert s.list_tombstones(a.d.scope, ["projects"]) |> ids() == ~w(e3 e2)
            assert s.list_tombstones(a.d.scope, []) == []
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "EntityStore transactions and networks" do
          test "CT6 reads inside a transaction what it wrote, and discards all of it when it fails" do
            a = adapters()
            s = a.d.entities

            write(a, fn tx ->
              :ok = s.save(tx, entity("e1", external_id: "X-1"))
              :added = s.add_link(tx, "e1", :claim, "c1")
              :ok = s.save_type(tx, entity_type("client"))
            end)

            assert_raise RuntimeError, "boom", fn ->
              write(a, fn tx ->
                :ok = s.save(tx, entity("e2", aliases: ["shared"]))
                :ok = s.delete(tx, "e1")
                :added = s.add_link(tx, "e2", :claim, "c1")
                :ok = s.remove_links(tx, "e1")
                :ok = s.delete_type(tx, "projects", "client")
                :ok = s.save_type(tx, entity_type("other"))
                :ok = s.save_tombstone(tx, tombstone("e1"))

                assert s.get(tx, "e2").id == "e2"
                assert s.get(tx, "e1") == nil
                assert s.list(tx, %{}) |> ids() == ~w(e2)
                assert s.find_by_names(tx, ["shared"]) |> ids() == ~w(e2)
                assert s.find_by_external_id(tx, "projects", "client", "X-1") == nil
                assert s.count_of_type(tx, "projects", "client") == 1
                assert s.counts(tx, nil) == [%{area: "projects", type: "client", count: 1}]
                assert s.links(tx, "e2") == [%{type: :claim, target_id: "c1"}]
                assert s.entities_of(tx, :claim, "c1") == ~w(e2)
                assert s.get_type(tx, "projects", "other").name == "other"
                assert s.list_types(tx, %{}) |> Enum.map(& &1.name) == ~w(other)
                assert s.get_tombstone(tx, "e1").id == "e1"
                assert s.list_tombstones(tx, nil) |> ids() == ~w(e1)
                raise "boom"
              end)
            end

            assert s.list(a.d.scope, %{}) |> ids() == ~w(e1)
            assert s.links(a.d.scope, "e1") == [%{type: :claim, target_id: "c1"}]
            assert s.entities_of(a.d.scope, :claim, "c1") == ~w(e1)
            assert s.list_types(a.d.scope, %{}) |> Enum.map(& &1.name) == ~w(client)
            assert s.list_tombstones(a.d.scope, nil) == []
          end

          test "CT6 gives the entities among the ids asked, and none of another network" do
            a = adapters()

            write(a, fn tx ->
              for id <- ~w(e1 e2 e3), do: :ok = a.d.entities.save(tx, entity(id))
            end)

            many = &(a.d.entities.get_many(a.d.scope, &1) |> ids() |> Enum.sort())
            assert many.(["e3", "e1", "nope"]) == ~w(e1 e3)
            assert many.([]) == []

            other = other_scope(a)
            assert a.d.entities.get_many(other, ["e1"]) == []
          end

          test "CT6 keeps the entities of each network apart" do
            a = adapters()
            s = a.d.entities
            b = %{a | d: %{a.d | scope: other_scope(a)}}

            write(a, fn tx ->
              :ok = s.save(tx, entity("e1", external_id: "X-1", aliases: ["shared"]))
              :added = s.add_link(tx, "e1", :claim, "c1")
              :ok = s.save_type(tx, entity_type("client"))
              :ok = s.save_tombstone(tx, tombstone("e9"))
            end)

            o = b.d.scope
            assert s.get(o, "e1") == nil
            assert s.list(o, %{}) == []
            assert s.find_by_names(o, ["shared"]) == []
            assert s.find_by_external_id(o, "projects", "client", "X-1") == nil
            assert s.count_of_type(o, "projects", "client") == 0
            assert s.counts(o, nil) == []
            assert s.links(o, "e1") == []
            assert s.entities_of(o, :claim, "c1") == []
            assert s.get_type(o, "projects", "client") == nil
            assert s.list_types(o, %{}) == []
            assert s.get_tombstone(o, "e9") == nil
            assert s.list_tombstones(o, nil) == []

            # the same identifiers are free in another network, and its writes change nothing here
            write(b, fn tx ->
              :ok = s.save(tx, entity("e1", external_id: "X-1", name: "Theirs"))
              assert s.add_link(tx, "e1", :claim, "c1") == :added
              :ok = s.remove_links(tx, "e1")
              :ok = s.delete(tx, "e1")
              :ok = s.delete_type(tx, "projects", "client")
            end)

            assert s.get(a.d.scope, "e1").name == "Name e1"
            assert s.find_by_names(a.d.scope, ["shared"]) |> ids() == ~w(e1)
            assert s.entities_of(a.d.scope, :claim, "c1") == ~w(e1)
            assert s.get_type(a.d.scope, "projects", "client").name == "client"
          end
        end
      end
    ]
  end
end
