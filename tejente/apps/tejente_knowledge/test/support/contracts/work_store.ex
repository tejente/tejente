defmodule Tejente.Knowledge.Test.Contracts.WorkStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "WorkStore" do
        test "CT2 gives back the work it was given, whole, and nil for one it does not hold" do
          a = adapters()

          rich =
            work("w1",
              description: "Check the facade.",
              acceptance: "Signed off.",
              priority: :high,
              state: :in_progress,
              due_at: day(9),
              assignees: [%{id: "ana", at: day(2), by: "marta"}],
              links: [%{type: :claim, id: "claim_1"}],
              claim: %{key: %{id: "k1", name: "claude"}, at: day(3)},
              history: [%{at: day(2), by: "marta", kind: :created, detail: nil, reason: nil}],
              case_id: "case_1",
              phase: "review",
              visit: 2,
              role: "role:partner",
              expected_time: "PT2H",
              expected_at: day(4),
              late_at: day(5)
            )

          write(a, &(:ok = a.d.work.save(&1, rich)))

          assert same_instants(a.d.work.get(a.d.scope, "w1")) == same_instants(rich)
          assert a.d.work.get(a.d.scope, "nope") == nil
        end

        test "XP15 keeps the system that has a work, and takes it off" do
          a = adapters()
          theirs = work("w1", system: "extsys_a", case_id: "case_1", phase: "build", visit: 1)
          write(a, &(:ok = a.d.work.save(&1, theirs)))
          assert a.d.work.get(a.d.scope, "w1").system == "extsys_a"

          write(a, &(:ok = a.d.work.save(&1, %{theirs | system: nil})))
          assert a.d.work.get(a.d.scope, "w1").system == nil
        end

        test "CT2 replaces the work on save, keeping its place in the list" do
          a = adapters()
          write(a, fn tx -> for id <- ~w(w1 w2 w3), do: :ok = a.d.work.save(tx, work(id)) end)

          write(
            a,
            &(:ok =
                a.d.work.save(&1, work("w1", title: "changed", state: :done, area: "projects")))
          )

          assert %{title: "changed", state: :done, area: "projects"} =
                   a.d.work.get(a.d.scope, "w1")

          assert a.d.work.list(a.d.scope, %{}) |> ids() == ~w(w1 w2 w3)
        end

        test "CT2 lists the works in creation order, by area and by state" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.work.save(tx, work("w1", area: "regulations", state: :open))
            :ok = a.d.work.save(tx, work("w2", area: "projects", state: :blocked))
            :ok = a.d.work.save(tx, work("w3", area: "regulations", state: :done))
            :ok = a.d.work.save(tx, work("w4", area: "building", state: :open))
          end)

          list = &(a.d.work.list(a.d.scope, &1) |> ids())
          assert list.(%{}) == ~w(w1 w2 w3 w4)
          assert list.(%{areas: nil, states: nil}) == ~w(w1 w2 w3 w4)
          assert list.(%{areas: ["regulations", "building"]}) == ~w(w1 w3 w4)
          assert list.(%{states: [:open, :blocked]}) == ~w(w1 w2 w4)
          assert list.(%{areas: ["regulations"], states: [:open]}) == ~w(w1)
          assert list.(%{areas: []}) == []
          assert list.(%{states: []}) == []
        end

        test "PF2 lists the works linked to some claims, whatever else they link to" do
          a = adapters()
          claim = &%{type: :claim, id: &1}

          write(a, fn tx ->
            :ok = a.d.work.save(tx, work("w1", links: [claim.("claim_1"), claim.("claim_2")]))
            :ok = a.d.work.save(tx, work("w2", links: [%{type: :document, id: "claim_1"}]))

            :ok =
              a.d.work.save(tx, work("w3", links: [%{type: :gap, id: "g"}, claim.("claim_2")]))

            :ok = a.d.work.save(tx, work("w4", links: [claim.("claim_1")], state: :done))
            :ok = a.d.work.save(tx, work("w5"))
          end)

          list = &(a.d.work.list(a.d.scope, &1) |> ids())
          assert list.(%{claims: ["claim_1"]}) == ~w(w1 w4)
          assert list.(%{claims: ["claim_2", "claim_1"], states: [:open]}) == ~w(w1 w3)
          assert list.(%{claims: ["claim_"]}) == []
          assert list.(%{claims: []}) == []
          assert list.(%{claims: nil}) == ~w(w1 w2 w3 w4 w5)
        end

        test "CT2 reads the works among some ids, ignoring the unknown ones and the empty list" do
          a = adapters()
          write(a, fn tx -> for id <- ~w(w1 w2 w3), do: :ok = a.d.work.save(tx, work(id)) end)

          many = &(a.d.work.get_many(a.d.scope, &1) |> ids() |> Enum.sort())
          assert many.(["w3", "w1", "nope"]) == ~w(w1 w3)
          assert many.([]) == []
          assert many.(["nope"]) == []
        end

        test "CT2 reads inside a transaction what the transaction wrote, and discards it when it fails" do
          a = adapters()
          write(a, &(:ok = a.d.work.save(&1, work("w1"))))

          assert_raise RuntimeError, "boom", fn ->
            a.d.uow.in_area(a.d.scope, "regulations", fn tx ->
              :ok = a.d.work.save(tx, work("w1", title: "inside"))
              :ok = a.d.work.save(tx, work("w2"))
              assert a.d.work.get(tx, "w1").title == "inside"
              assert a.d.work.list(tx, %{}) |> ids() == ~w(w1 w2)
              raise "boom"
            end)
          end

          assert a.d.work.get(a.d.scope, "w1").title == "w1"
          assert a.d.work.list(a.d.scope, %{}) |> ids() == ~w(w1)
        end

        test "CT2 keeps the works of each network apart" do
          a = adapters()
          other = other_scope(a)
          write(a, &(:ok = a.d.work.save(&1, work("w1"))))

          assert a.d.work.get(other, "w1") == nil
          assert a.d.work.get_many(other, ["w1"]) == []
          assert a.d.work.list(other, %{}) == []
          assert a.d.work.count_by_area(other, ["regulations"], [:open]) == %{}

          other_tx = Tejente.Knowledge.Shared.Domain.Tx.new(other, ["regulations"])
          :ok = a.d.work.save(other_tx, work("w1", title: "theirs"))

          assert a.d.work.get(a.d.scope, "w1").title == "w1"
          assert a.d.work.get(other, "w1").title == "theirs"
        end
      end
    end
  end
end
