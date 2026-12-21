defmodule Tejente.Knowledge.Test.Contracts.CaseStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "CaseStore" do
        test "CT5 gives back the case it was given, whole, and nil for one it does not hold" do
          a = adapters()

          rich =
            stored_case("c1",
              state: :cancelled,
              ended_at: day(4),
              stalled: %{reason: "blocked", since: day(3)},
              reason: "no longer needed",
              steps: [%{phase: "draft", visit: 1, work_id: "w1", opened_at: day(1)}],
              attachments: [%{type: :claim, id: "claim_1", phase: "draft", at: day(2)}],
              history: [%{at: day(1), by: "marta", kind: :started, detail: %{}, reason: nil}]
            )

          write(a, &(:ok = a.d.cases.save(&1, rich)))

          assert same_instants(a.d.cases.get(a.d.scope, "c1")) == same_instants(rich)
          assert a.d.cases.get(a.d.scope, "nope") == nil
        end

        test "CT5 lists the cases in creation order, by area and by state, keeping a replaced one in place" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.cases.save(tx, stored_case("c3"))
            :ok = a.d.cases.save(tx, stored_case("c1", area: "projects", state: :done))
            :ok = a.d.cases.save(tx, stored_case("c4", state: :cancelled))
            :ok = a.d.cases.save(tx, stored_case("c2", area: "building"))
          end)

          write(a, &(:ok = a.d.cases.save(&1, stored_case("c3", state: :done, phase: nil))))

          list = &(a.d.cases.list(a.d.scope, &1) |> ids())
          assert list.(%{}) == ~w(c3 c1 c4 c2)
          assert list.(%{areas: nil, states: nil}) == ~w(c3 c1 c4 c2)
          assert list.(%{areas: ["regulations", "building"]}) == ~w(c3 c4 c2)
          assert list.(%{states: [:done, :cancelled]}) == ~w(c3 c1 c4)
          assert list.(%{areas: ["regulations"], states: [:done]}) == ~w(c3)
          assert list.(%{areas: []}) == []
          assert list.(%{states: []}) == []
          assert %{state: :done, phase: nil} = a.d.cases.get(a.d.scope, "c3")
        end

        test "CT5 reads inside a transaction what it wrote, and discards it when it fails" do
          a = adapters()
          s = a.d.scope
          write(a, &(:ok = a.d.cases.save(&1, stored_case("c1"))))

          assert_raise RuntimeError, "boom", fn ->
            write(a, fn tx ->
              :ok = a.d.cases.save(tx, stored_case("c1", state: :done))
              :ok = a.d.cases.save(tx, stored_case("c2"))
              assert a.d.cases.get(tx, "c1").state == :done
              assert a.d.cases.list(tx, %{}) |> ids() == ~w(c1 c2)
              raise "boom"
            end)
          end

          assert a.d.cases.get(s, "c1").state == :open
          assert a.d.cases.list(s, %{}) |> ids() == ~w(c1)
        end

        test "CT5 keeps the cases of each network apart" do
          a = adapters()
          other = other_scope(a)
          write(a, &(:ok = a.d.cases.save(&1, stored_case("c1"))))

          assert a.d.cases.get(other, "c1") == nil
          assert a.d.cases.list(other, %{}) == []

          tx = Tejente.Knowledge.Shared.Domain.Tx.new(other, ["regulations"])
          :ok = a.d.cases.save(tx, stored_case("c1", name: "theirs"))

          assert a.d.cases.get(a.d.scope, "c1").name == "c1"
          assert a.d.cases.get(other, "c1").name == "theirs"
        end
      end
    end
  end
end
