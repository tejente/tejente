defmodule Tejente.Knowledge.Test.Contracts.UndoStoresContract do
  @moduledoc false

  # What undoing a decision asks of the stores (ADR-135).
  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "OutboxStore by event" do
        test "DE31 gives the notices of the events asked for, delivered or not" do
          a = adapters()
          other = item("n3")
          other = %{other | event: %{other.event | id: "event_9"}}

          write(a, fn tx ->
            for notice <- [item("n1"), item("n2"), other],
                do: :ok = a.d.outbox.enqueue(tx, notice)
          end)

          :ok = a.d.outbox.mark_delivered(a.d.scope, ["n1"])
          assert ids(a.d.outbox.of_events(a.d.scope, ["event_1"])) == ["n1", "n2"]

          assert ids(a.d.outbox.of_events(a.d.scope, ["event_9", "event_1"])) == [
                   "n1",
                   "n2",
                   "n3"
                 ]

          assert a.d.outbox.of_events(a.d.scope, ["event_2"]) == []
          assert a.d.outbox.of_events(a.d.scope, []) == []
        end
      end

      describe "AreaGuideStore by claim" do
        test "DE25 removes only the examples of the area that name the claim" do
          a = adapters()
          example = &%{kind: :rejected, claim_text: &1, claim: &2}

          write(a, fn tx ->
            :ok = a.d.guides.add_example(tx, "regulations", example.("a", "claim_1"))
            :ok = a.d.guides.add_example(tx, "regulations", example.("a", "claim_2"))
            :ok = a.d.guides.add_example(tx, "regulations", %{kind: :rejected, claim_text: "a"})
            :ok = a.d.guides.add_example(tx, "projects", example.("a", "claim_1"))
          end)

          write(a, &(:ok = a.d.guides.remove_examples(&1, "regulations", "claim_1")))

          left = &Enum.map(a.d.guides.similar(a.d.scope, &1, "x", 10), fn e -> e[:claim] end)
          assert left.("regulations") == ["claim_2", nil]
          assert left.("projects") == ["claim_1"]
        end
      end
    end
  end
end
