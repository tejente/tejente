defmodule Tejente.Knowledge.Test.Contracts.AiUsageContract do
  @moduledoc false

  # The port is written outside transactions, so there is no rollback to check.
  defmacro __using__(_opts), do: [calls(), credits_by_network()]

  defp calls do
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

        test "CT6 AIK9 adds up what a network spent with its credit since an instant" do
          a = adapters()
          s = a.d.scope
          other = other_scope(a)

          for entry <- [
                ai_call("0.1", at: day(9), ai_credit: true),
                ai_call("0.2", at: day(10), ai_credit: true),
                ai_call("0.4", at: day(11), ai_credit: true),
                ai_call("0.8", at: day(12)),
                ai_call("1.6", at: day(13), ai_credit: false)
              ],
              do: :ok = a.d.ai_usage.record(s, entry)

          :ok = a.d.ai_usage.record(other, ai_call("3.2", at: day(12), ai_credit: true))

          assert Decimal.equal?(a.d.ai_usage.credit_spent(s, day(10)), "0.6")
          assert Decimal.equal?(a.d.ai_usage.credit_spent(s, day(14)), 0)
        end

        test "CT6 AIK9 adds the calls paid with credit to the month they were made in, for the instance" do
          a = adapters()
          s = a.d.scope
          other = other_scope(a)
          month = Date.beginning_of_month(DateTime.to_date(day(10)))
          spent = &a.d.ai_usage.month_spent(s, &1)

          assert Decimal.equal?(spent.(month), 0)
          :ok = a.d.ai_usage.record(s, ai_call("0.1", at: day(10), ai_credit: true))
          :ok = a.d.ai_usage.record(other, ai_call("0.00000000014", at: day(11), ai_credit: true))
          :ok = a.d.ai_usage.record(s, ai_call("5", at: day(11)))

          :ok =
            a.d.ai_usage.record(
              s,
              ai_call("7", at: DateTime.add(day(31), 5, :day), ai_credit: true)
            )

          assert Decimal.equal?(spent.(month), "0.1000000001")
          assert Decimal.equal?(spent.(Date.shift(month, month: 1)), 7)
          assert Decimal.equal?(spent.(Date.shift(month, month: -1)), 0)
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

  # its own block: one quote holds only so much
  defp credits_by_network do
    quote location: :keep do
      describe "AiUsage of several networks" do
        test "CT6 OR21 adds up what each network spent with its credit, each since its own instant" do
          a = adapters()
          s = a.d.scope
          other = other_scope(a)

          for entry <- [
                ai_call("0.1", at: day(9), ai_credit: true),
                ai_call("0.2", at: day(10), ai_credit: true),
                ai_call("0.8", at: day(12))
              ],
              do: :ok = a.d.ai_usage.record(s, entry)

          :ok = a.d.ai_usage.record(other, ai_call("0.4", at: day(11), ai_credit: true))

          spent =
            a.d.ai_usage.credits_spent(s, %{
              s.network_id => day(10),
              other.network_id => day(12),
              "with-no-call" => day(1)
            })

          assert Decimal.equal?(spent[s.network_id], a.d.ai_usage.credit_spent(s, day(10)))
          assert Decimal.equal?(spent[s.network_id], "0.2")
          assert Decimal.equal?(spent[other.network_id], 0)
          assert Decimal.equal?(spent["with-no-call"], 0)
          assert a.d.ai_usage.credits_spent(s, %{}) == %{}
        end
      end
    end
  end
end
