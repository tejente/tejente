defmodule Tejente.Knowledge.Test.Contracts.PointerStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "PointerStore pointers" do
          test "CT5 gives back the pointer it was given, whole, and nil for one it does not hold" do
            a = adapters()

            rich =
              pointer("p1",
                updated_at: day(2),
                decided_by: "luis",
                decided_at: day(2),
                reason: "fine",
                state: :active,
                health: :broken,
                last_verified_at: day(3),
                verified_by: "ana",
                broken_reason: "moved",
                broken_at: day(4),
                episode: %{kind: :broken, since: day(4), notified_at: nil, gap_id: "gap_1"},
                history: [%{at: day(1), by: "marta", kind: :proposed}]
              )

            write(a, &(:ok = a.d.pointers.save(&1, rich)))

            assert same_instants(a.d.pointers.get(a.d.scope, "p1")) == same_instants(rich)
            assert same_instants(a.d.pointers.list(a.d.scope, %{})) == same_instants([rich])
            assert a.d.pointers.get(a.d.scope, "nope") == nil

            cleared = pointer("p1", state: :active)
            write(a, &(:ok = a.d.pointers.save(&1, cleared)))
            assert same_instants(a.d.pointers.get(a.d.scope, "p1")) == same_instants(cleared)
          end

          test "CT5 gives the pointers among the ids asked, whole, and none of another network" do
            a = adapters()
            kept = pointer("p1", state: :active, health: :broken, broken_reason: "moved")

            write(a, fn tx ->
              :ok = a.d.pointers.save(tx, kept)
              :ok = a.d.pointers.save(tx, pointer("p2"))
            end)

            many = &(a.d.pointers.get_many(a.d.scope, &1) |> ids() |> Enum.sort())
            assert many.(["p2", "p1", "nope"]) == ~w(p1 p2)
            assert many.([]) == []

            assert same_instants(a.d.pointers.get_many(a.d.scope, ["p1"])) ==
                     same_instants([kept])

            other = other_scope(a)
            assert a.d.pointers.get_many(other, ["p1"]) == []
          end

          test "PF16 lists the pointers that point at any of the destinations asked, in creation order" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.pointers.save(tx, pointer("p3", destination: "e2", state: :active))
              :ok = a.d.pointers.save(tx, pointer("p1", destination: "e1", state: :active))
              :ok = a.d.pointers.save(tx, pointer("p2", destination: "e3", state: :active))
              :ok = a.d.pointers.save(tx, pointer("p4", destination: "e2", state: :retired))
            end)

            list = &(a.d.pointers.list(a.d.scope, &1) |> ids())
            assert list.(%{destinations: ["e2", "e1", "nope"]}) == ~w(p3 p1 p4)
            assert list.(%{destinations: ["e2", "e1"], states: [:active]}) == ~w(p3 p1)
            assert list.(%{destinations: nil}) == ~w(p3 p1 p2 p4)
            assert list.(%{destinations: []}) == []
            assert a.d.pointers.list(other_scope(a), %{destinations: ["e1"]}) == []
          end

          test "CT5 lists the pointers in creation order, by area and by state, keeping a replaced one in place" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.pointers.save(tx, pointer("p3"))
              :ok = a.d.pointers.save(tx, pointer("p1", area: "projects", state: :active))
              :ok = a.d.pointers.save(tx, pointer("p4", state: :retired))
              :ok = a.d.pointers.save(tx, pointer("p2", area: "building"))
            end)

            write(a, &(:ok = a.d.pointers.save(&1, pointer("p3", state: :active))))

            list = &(a.d.pointers.list(a.d.scope, &1) |> ids())
            assert list.(%{}) == ~w(p3 p1 p4 p2)
            assert list.(%{areas: nil, states: nil}) == ~w(p3 p1 p4 p2)
            assert list.(%{areas: ["regulations", "building"]}) == ~w(p3 p4 p2)
            assert list.(%{states: [:active, :retired]}) == ~w(p3 p1 p4)
            assert list.(%{areas: ["regulations"], states: [:active]}) == ~w(p3)
            assert list.(%{areas: []}) == []
            assert list.(%{states: []}) == []
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "PointerStore revisions" do
          test "PF16 gives the revisions of several pointers at once, in creation order" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok = a.d.pointers.save_revision(tx, pointer_revision("r3"))
              :ok = a.d.pointers.save_revision(tx, pointer_revision("r1", pointer_id: "p2"))
              :ok = a.d.pointers.save_revision(tx, pointer_revision("r4", pointer_id: "p3"))
              :ok = a.d.pointers.save_revision(tx, pointer_revision("r2"))
              assert a.d.pointers.revisions_of(tx, ["p2"]) |> ids() == ~w(r1)
            end)

            write(a, &(:ok = a.d.pointers.save_revision(&1, pointer_revision("r3"))))

            assert a.d.pointers.revisions_of(s, ["p2", "p1", "p1", "nope"]) |> ids() ==
                     ~w(r3 r1 r2)

            assert a.d.pointers.revisions_of(s, []) == []
            assert a.d.pointers.revisions_of(other_scope(a), ["p1", "p2"]) == []
          end

          test "CT5 gives back the revision it was given and lists them in creation order" do
            a = adapters()
            s = a.d.scope

            rich =
              pointer_revision("r3",
                mcp: "drive",
                locator: "/a",
                tool: "read",
                params: %{"path" => "/a"},
                skill: "facades",
                procedure: "open it",
                access_note: "ask",
                contact: "ana",
                decided_by: "luis",
                decided_at: day(2),
                reason: "ok",
                state: :approved
              )

            write(a, fn tx ->
              :ok = a.d.pointers.save_revision(tx, rich)

              :ok =
                a.d.pointers.save_revision(
                  tx,
                  pointer_revision("r1", pointer_id: "p2", area: "projects")
                )

              :ok = a.d.pointers.save_revision(tx, pointer_revision("r4"))
              :ok = a.d.pointers.save_revision(tx, pointer_revision("r2", area: "building"))
            end)

            assert same_instants(a.d.pointers.get_revision(s, "r3")) == same_instants(rich)
            assert a.d.pointers.get_revision(s, "nope") == nil
            assert a.d.pointers.revisions(s, "p1") |> ids() == ~w(r3 r4 r2)
            assert a.d.pointers.revisions(s, "nope") == []

            write(
              a,
              &(:ok = a.d.pointers.save_revision(&1, pointer_revision("r3", state: :rejected)))
            )

            assert a.d.pointers.get_revision(s, "r3").state == :rejected

            list = &(a.d.pointers.list_revisions(s, &1) |> ids())
            assert list.(%{}) == ~w(r3 r1 r4 r2)
            assert list.(%{areas: nil, states: nil}) == ~w(r3 r1 r4 r2)
            assert list.(%{areas: ["regulations", "building"]}) == ~w(r3 r4 r2)
            assert list.(%{states: [:pending]}) == ~w(r1 r4 r2)
            assert list.(%{areas: ["regulations"], states: [:rejected]}) == ~w(r3)
            assert list.(%{areas: []}) == []
            assert list.(%{states: []}) == []
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "PointerStore links" do
          test "CT5 keeps one link for each pointer and origin, in creation order" do
            a = adapters()
            s = a.d.scope
            assert a.d.pointers.links_of(s, "p1") == []

            write(a, fn tx ->
              :ok = a.d.pointers.put_link(tx, pointer_link("p1", "claim_9"))
              :ok = a.d.pointers.put_link(tx, pointer_link("p2", "claim_9"))
              :ok = a.d.pointers.put_link(tx, pointer_link("p1", "claim_2"))
              :ok = a.d.pointers.put_link(tx, pointer_link("p1", "claim_9", "as entity", :entity))
              :ok = a.d.pointers.put_link(tx, pointer_link("p1", "claim_9", "changed"))
            end)

            assert a.d.pointers.links_of(s, "p1") == [
                     pointer_link("p1", "claim_9", "changed"),
                     pointer_link("p1", "claim_2"),
                     pointer_link("p1", "claim_9", "as entity", :entity)
                   ]

            assert a.d.pointers.links_from(s, :claim, ["claim_2", "claim_9"]) == [
                     pointer_link("p1", "claim_9", "changed"),
                     pointer_link("p2", "claim_9"),
                     pointer_link("p1", "claim_2")
                   ]

            assert a.d.pointers.links_from(s, :entity, ["claim_9", "claim_2"]) == [
                     pointer_link("p1", "claim_9", "as entity", :entity)
                   ]

            assert a.d.pointers.links_from(s, :claim, []) == []
            assert a.d.pointers.links_from(s, :claim, ["nope"]) == []

            write(a, fn tx ->
              :ok = a.d.pointers.delete_link(tx, "p1", :claim, "claim_9")
              :ok = a.d.pointers.delete_link(tx, "p1", :claim, "nope")
            end)

            assert a.d.pointers.links_of(s, "p1") == [
                     pointer_link("p1", "claim_2"),
                     pointer_link("p1", "claim_9", "as entity", :entity)
                   ]

            assert a.d.pointers.links_of(s, "p2") == [pointer_link("p2", "claim_9")]
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "PointerStore transactions and networks" do
          test "CT5 reads inside a transaction what it wrote, and discards all of it when it fails" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok = a.d.pointers.save(tx, pointer("p1"))
              :ok = a.d.pointers.put_link(tx, pointer_link("p1", "claim_1"))
            end)

            assert_raise RuntimeError, "boom", fn ->
              write(a, fn tx ->
                :ok = a.d.pointers.save(tx, pointer("p1", state: :active))
                :ok = a.d.pointers.save(tx, pointer("p2"))
                :ok = a.d.pointers.save_revision(tx, pointer_revision("r1"))
                :ok = a.d.pointers.delete_link(tx, "p1", :claim, "claim_1")
                :ok = a.d.pointers.put_link(tx, pointer_link("p1", "claim_2"))

                assert a.d.pointers.get(tx, "p1").state == :active
                assert a.d.pointers.list(tx, %{}) |> ids() == ~w(p1 p2)
                assert a.d.pointers.get_revision(tx, "r1").id == "r1"
                assert a.d.pointers.revisions(tx, "p1") |> ids() == ~w(r1)
                assert a.d.pointers.list_revisions(tx, %{}) |> ids() == ~w(r1)
                assert a.d.pointers.links_of(tx, "p1") == [pointer_link("p1", "claim_2")]
                assert a.d.pointers.links_from(tx, :claim, ["claim_1"]) == []
                raise "boom"
              end)
            end

            assert a.d.pointers.get(s, "p1").state == :proposed
            assert a.d.pointers.list(s, %{}) |> ids() == ~w(p1)
            assert a.d.pointers.list_revisions(s, %{}) == []
            assert a.d.pointers.links_of(s, "p1") == [pointer_link("p1", "claim_1")]
          end

          test "CT5 keeps the pointers of each network apart" do
            a = adapters()
            s = a.d.scope
            other = other_scope(a)

            write(a, fn tx ->
              :ok = a.d.pointers.save(tx, pointer("p1"))
              :ok = a.d.pointers.save_revision(tx, pointer_revision("r1"))
              :ok = a.d.pointers.put_link(tx, pointer_link("p1", "claim_1"))
            end)

            assert a.d.pointers.get(other, "p1") == nil
            assert a.d.pointers.list(other, %{}) == []
            assert a.d.pointers.get_revision(other, "r1") == nil
            assert a.d.pointers.revisions(other, "p1") == []
            assert a.d.pointers.list_revisions(other, %{}) == []
            assert a.d.pointers.links_of(other, "p1") == []
            assert a.d.pointers.links_from(other, :claim, ["claim_1"]) == []

            tx = Tejente.Knowledge.Shared.Domain.Tx.new(other, ["regulations"])
            :ok = a.d.pointers.save(tx, pointer("p1", state: :active))
            :ok = a.d.pointers.put_link(tx, pointer_link("p1", "claim_1", "theirs"))
            :ok = a.d.pointers.delete_link(tx, "p1", :claim, "claim_1")

            assert a.d.pointers.get(s, "p1").state == :proposed
            assert a.d.pointers.links_of(s, "p1") == [pointer_link("p1", "claim_1")]
          end
        end
      end
    ]
  end
end
