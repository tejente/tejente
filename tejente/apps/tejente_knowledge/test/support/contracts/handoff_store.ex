defmodule Tejente.Knowledge.Test.Contracts.HandoffStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "HandoffStore" do
        test "CT2 gives back the handoff it was given, whole, and nil for one it does not hold" do
          a = adapters()

          full =
            handoff("h1",
              agent: %{id: "k1", name: "claude"},
              messages: [%{id: "m1", by: "marta", at: day(1), text: "Look at zone B."}],
              acks: [%{by: "ana", at: day(2)}],
              status: :acknowledged,
              supersedes: "h0",
              superseded_by: "h2"
            )

          write(a, &(:ok = a.d.handoffs.save(&1, full)))

          assert same_instants(a.d.handoffs.get(a.d.scope, "h1")) == same_instants(full)
          assert a.d.handoffs.get(a.d.scope, "nope") == nil
        end

        test "CT2 lists every handoff in insertion order and keeps the place of one saved again" do
          a = adapters()
          assert a.d.handoffs.list(a.d.scope) == []

          write(a, fn tx ->
            for id <- ~w(h2 h1 h3), do: :ok = a.d.handoffs.save(tx, handoff(id))
          end)

          write(a, &(:ok = a.d.handoffs.save(&1, handoff("h2", status: :closed))))

          assert a.d.handoffs.list(a.d.scope) |> ids() == ~w(h2 h1 h3)
          assert a.d.handoffs.get(a.d.scope, "h2").status == :closed
        end

        test "CT2 deletes a handoff and does nothing for one that is not there" do
          a = adapters()
          write(a, fn tx -> for id <- ~w(h1 h2), do: :ok = a.d.handoffs.save(tx, handoff(id)) end)

          write(a, fn tx ->
            :ok = a.d.handoffs.delete(tx, "h1")
            :ok = a.d.handoffs.delete(tx, "nope")
          end)

          assert a.d.handoffs.get(a.d.scope, "h1") == nil
          assert a.d.handoffs.list(a.d.scope) |> ids() == ~w(h2)

          write(a, &(:ok = a.d.handoffs.save(&1, handoff("h1"))))
          assert a.d.handoffs.list(a.d.scope) |> ids() == ~w(h2 h1)
        end

        test "CT2 discards what a failed transaction saved or deleted" do
          a = adapters()
          write(a, &(:ok = a.d.handoffs.save(&1, handoff("h1"))))

          assert_raise RuntimeError, "boom", fn ->
            a.d.uow.in_area(a.d.scope, "regulations", fn tx ->
              :ok = a.d.handoffs.delete(tx, "h1")
              :ok = a.d.handoffs.save(tx, handoff("h2"))
              assert a.d.handoffs.list(tx) |> ids() == ~w(h2)
              raise "boom"
            end)
          end

          assert a.d.handoffs.list(a.d.scope) |> ids() == ~w(h1)
        end

        test "CT2 keeps the handoffs of each network apart" do
          a = adapters()
          other = other_scope(a)
          write(a, &(:ok = a.d.handoffs.save(&1, handoff("h1"))))

          assert a.d.handoffs.get(other, "h1") == nil
          assert a.d.handoffs.list(other) == []

          other_tx = Tejente.Knowledge.Shared.Domain.Tx.new(other, ["regulations"])
          :ok = a.d.handoffs.delete(other_tx, "h1")
          assert a.d.handoffs.list(a.d.scope) |> ids() == ~w(h1)
        end
      end
    end
  end
end
