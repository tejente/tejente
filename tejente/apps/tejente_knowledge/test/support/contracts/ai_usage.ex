defmodule Tejente.Knowledge.Test.Contracts.AiUsageContract do
  @moduledoc false

  # The port is written outside transactions, so there is no rollback to check.
  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "AiUsage" do
        test "CT6 adds up the cost of the network between two instants, both included" do
          a = adapters()
          s = a.d.scope
          all = %{from: day(1), to: day(28)}
          money = &Decimal.equal?(a.d.ai_usage.total(s, &1), &2)

          assert money.(all, 0)

          for entry <- [
                ai_call("0.1", at: day(10), actor_id: "ana"),
                ai_call("0.2", at: day(11), actor_id: "luis"),
                ai_call("0.4", at: day(12), actor_id: "ana", status: "error"),
                ai_call("0.8", at: day(13))
              ],
              do: :ok = a.d.ai_usage.record(s, entry)

          assert money.(all, Decimal.new("1.5"))
          assert money.(%{from: day(11), to: day(12)}, Decimal.new("0.6"))
          assert money.(Map.put(all, :actor_id, "ana"), Decimal.new("0.5"))
          assert money.(Map.put(all, :actor_id, nil), Decimal.new("1.5"))
          assert money.(Map.put(all, :actor_id, "nobody"), 0)
          assert money.(%{from: day(14), to: day(28)}, 0)
        end

        test "CT6 adds up the cost of each document and job asked for, keeping ten decimals" do
          a = adapters()
          s = a.d.scope

          for entry <- [
                ai_call("0.1", document_id: "d2", job_id: "j10"),
                ai_call("0.2", document_id: "d2", job_id: "j2"),
                ai_call("0.00000000014", document_id: "d10"),
                ai_call("0.00000000014", document_id: "d10"),
                ai_call("0.4")
              ],
              do: :ok = a.d.ai_usage.record(s, entry)

          costs = fn column, ids ->
            Map.new(a.d.ai_usage.cost_of(s, column, ids), fn {id, cost} ->
              {id, cost |> Decimal.normalize() |> Decimal.to_string(:normal)}
            end)
          end

          assert costs.(:document_id, ["d2", "d10", "d9"]) == %{
                   "d2" => "0.3",
                   "d10" => "0.0000000002"
                 }

          assert costs.(:document_id, ["d10"]) == %{"d10" => "0.0000000002"}
          assert costs.(:job_id, ["j2", "j10"]) == %{"j2" => "0.2", "j10" => "0.1"}
          assert costs.(:job_id, []) == %{}
          assert costs.(:document_id, []) == %{}
        end

        test "CT6 refuses a kind, a cost source or a status the table does not take" do
          a = adapters()
          s = a.d.scope

          for {constraint, field} <- [
                {"ai_usage_log_kind", [kind: "image"]},
                {"ai_usage_log_cost_source", [cost_source: "guess"]},
                {"ai_usage_log_status", [status: "late"]}
              ] do
            message =
              try do
                a.d.ai_usage.record(s, ai_call("1", field))
                "saved"
              rescue
                e -> Exception.message(e)
              end

            assert message =~ constraint
          end

          :ok = a.d.ai_usage.record(s, ai_call("1", kind: "decision", cost_source: "none"))
          assert Decimal.equal?(a.d.ai_usage.total(s, %{from: day(1), to: day(28)}), 1)
        end

        test "CT6 keeps the spending of each network apart, and apart from the calls of no network" do
          a = adapters()
          s = a.d.scope
          other = other_scope(a)
          all = %{from: day(1), to: day(28)}

          :ok = a.d.ai_usage.record(s, ai_call("1", document_id: "d1"))
          :ok = a.d.ai_usage.record(other, ai_call("2", document_id: "d1"))
          :ok = a.d.ai_usage.record(nil, ai_call("4", document_id: "d1"))

          assert Decimal.equal?(a.d.ai_usage.total(s, all), 1)
          assert Decimal.equal?(a.d.ai_usage.total(other, all), 2)
          assert %{"d1" => cost} = a.d.ai_usage.cost_of(other, :document_id, ["d1"])
          assert Decimal.equal?(cost, 2)
        end
      end
    end
  end
end
