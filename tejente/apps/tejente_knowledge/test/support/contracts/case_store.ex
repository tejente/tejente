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

        test "WF85 lists the cases of one workflow, of one version of it, and no more than the limit" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.cases.save(tx, stored_case("c1"))
            :ok = a.d.cases.save(tx, stored_case("c2", workflow_id: "f2"))
            :ok = a.d.cases.save(tx, stored_case("c3", version: 2, version_id: "v2"))
            :ok = a.d.cases.save(tx, stored_case("c4", area: "building"))
          end)

          list = &(a.d.cases.list(a.d.scope, &1) |> ids())
          assert list.(%{workflow_id: "f1"}) == ~w(c1 c3 c4)
          assert list.(%{workflow_id: "f1", version: 2}) == ~w(c3)
          assert list.(%{workflow_id: "f1", version: 1, areas: ["regulations"]}) == ~w(c1)
          assert list.(%{workflow_id: "f1", version: nil, limit: nil}) == ~w(c1 c3 c4)
          assert list.(%{workflow_id: "f1", limit: 2}) == ~w(c1 c3)
          assert list.(%{workflow_id: "none"}) == []
        end

        test "WF85 lists the cases that may hold something of a period, comparing instants and not texts" do
          a = adapters()
          since = day(10)
          until = day(20)
          instant = &DateTime.add(&1, &2, :microsecond)

          ended = fn id, created, at ->
            stored_case(id, state: :done, created_at: created, ended_at: at)
          end

          write(a, fn tx ->
            for c <- [
                  ended.("before", day(1), instant.(since, -1)),
                  ended.("on_since", day(1), since),
                  # "10:00:00.500000Z" sorts before "10:00:00Z" as text
                  ended.("just_after", day(1), instant.(since, 500_000)),
                  ended.("after_until", day(1), day(25)),
                  ended.("born_on_until", until, day(25)),
                  ended.("born_later", instant.(until, 1), day(25)),
                  stored_case("cancelled_before",
                    state: :cancelled,
                    ended_at: day(2)
                  ),
                  stored_case("open_old"),
                  stored_case("open_later", created_at: day(28)),
                  stored_case("unknown_end", state: :done, ended_at: nil)
                ],
                do: :ok = a.d.cases.save(tx, c)
          end)

          assert a.d.cases.list(a.d.scope, %{period: %{since: since, until: until}}) |> ids() ==
                   ~w(on_since just_after after_until born_on_until open_old open_later unknown_end)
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
