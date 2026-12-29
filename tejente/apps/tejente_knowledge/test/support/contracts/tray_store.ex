defmodule Tejente.Knowledge.Test.Contracts.TrayStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        alias Tejente.Knowledge.Pending.Domain.Tray

        defp saved_instants(a, key) do
          next = a.d.trays.get(a.d.scope, key).next_by_source
          next && Map.new(next, fn {source, at} -> {source, at && same_instants(at)} end)
        end

        describe "TrayStore" do
          test "CT2 keeps a requested tray waiting, lists the trays by key and replaces a request" do
            a = adapters()
            s = a.d.scope
            assert a.d.trays.get(s, "k-1") == nil
            assert a.d.trays.list(s) == []

            :ok =
              a.d.trays.request(
                s,
                tray("k-2", key_name: "two", permissions: ["knowledge.claim.read"])
              )

            :ok =
              a.d.trays.request(
                s,
                tray("k-1", available: ["gap"], ceiling: :write, fingerprint: "f1")
              )

            assert %Tray{
                     key_id: "k-1",
                     ready: false,
                     available: ["gap"],
                     ceiling: :write,
                     fingerprint: "f1"
                   } =
                     a.d.trays.get(s, "k-1")

            assert Enum.map(a.d.trays.list(s), & &1.key_id) == ["k-1", "k-2"]

            :ok = a.d.trays.request(s, tray("k-1", actor_id: "luis", key_name: "renamed"))

            assert %Tray{actor_id: "luis", key_name: "renamed", available: []} =
                     a.d.trays.get(s, "k-1")

            assert length(a.d.trays.list(s)) == 2
          end

          test "CT2 saves a tray with its dates and keeps them when it is requested again" do
            a = adapters()
            s = a.d.scope

            tray =
              tray("k-1", ready: true, due_at: day(5), verified_at: day(2), fingerprint: "f1")

            :ok = a.d.trays.put(s, tray, [], [])

            assert %Tray{ready: true, fingerprint: "f1", due_at: due, verified_at: verified} =
                     a.d.trays.get(s, "k-1")

            assert {DateTime.compare(due, day(5)), DateTime.compare(verified, day(2))} ==
                     {:eq, :eq}

            :ok = a.d.trays.request(s, tray("k-1", fingerprint: "f2"))

            assert %Tray{ready: false, fingerprint: "f2", due_at: due, verified_at: verified} =
                     a.d.trays.get(s, "k-1")

            assert {DateTime.compare(due, day(5)), DateTime.compare(verified, day(2))} ==
                     {:eq, :eq}
          end

          test "PF26 keeps the instants by source, and any other write of the tray forgets them" do
            a = adapters()
            s = a.d.scope
            kept = %{expiring: day(5), work: nil}

            put = fn ->
              a.d.trays.put(s, tray("k-1", ready: true, next_by_source: kept), [], [])
            end

            instants = fn -> saved_instants(a, "k-1") end

            written = %{expiring: same_instants(day(5)), work: nil}

            :ok = put.()
            assert instants.() == written

            # written again with the same instants, as the hourly check does
            :ok = put.()
            assert instants.() == written

            :ok = a.d.trays.request(s, tray("k-1"))
            assert instants.() == nil

            :ok = put.()
            :ok = a.d.trays.mark_stale(s, "k-1")
            assert instants.() == nil

            :ok = a.d.trays.put(s, tray("k-1", ready: true), [], [])
            assert instants.() == nil
          end

          test "CT2 marks a tray to be built again, and leaves alone one that does not exist" do
            a = adapters()
            s = a.d.scope
            :ok = a.d.trays.put(s, tray("k-1", ready: true), [], [])

            :ok = a.d.trays.mark_stale(s, "k-1")
            :ok = a.d.trays.mark_stale(s, "k-none")

            assert %Tray{ready: false} = a.d.trays.get(s, "k-1")
            assert a.d.trays.get(s, "k-none") == nil
            assert Enum.map(a.d.trays.list(s), & &1.key_id) == ["k-1"]
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        alias Tejente.Knowledge.Pending.Domain.Tray

        describe "TrayStore items" do
          test "CT2 replaces the items of the given types, of every type, or none" do
            a = adapters()
            s = a.d.scope

            keys = fn ->
              s |> then(&a.d.trays.items(&1, "k-1")) |> Enum.map(&{&1.type, &1.id}) |> Enum.sort()
            end

            first = [
              tray_item(:gap, "g1",
                area: "regulations",
                urgency: :blocks,
                covers: [{:work, "w1"}]
              ),
              tray_item(:work, "w1", expires_at: day(9), urgency: :expires),
              tray_item(:handoff, "h1")
            ]

            :ok = a.d.trays.put(s, tray("k-1", ready: true), first, :all)
            assert keys.() == [gap: "g1", handoff: "h1", work: "w1"]

            assert Enum.sort_by(a.d.trays.items(s, "k-1"), &{&1.type, &1.id}) ==
                     Enum.sort_by(first, &{&1.type, &1.id})

            :ok = a.d.trays.put(s, tray("k-1", ready: true), [tray_item(:gap, "g2")], [:gap])
            assert keys.() == [gap: "g2", handoff: "h1", work: "w1"]

            :ok = a.d.trays.put(s, tray("k-1", ready: true), [tray_item(:work, "w9")], [])
            assert keys.() == [gap: "g2", handoff: "h1", work: "w1"]

            :ok = a.d.trays.put(s, tray("k-1", ready: true), [tray_item(:work, "w2")], :all)
            assert keys.() == [work: "w2"]
          end

          test "CT2 keeps one item for each type and id" do
            a = adapters()
            s = a.d.scope
            :ok = a.d.trays.put(s, tray("k-1"), [tray_item(:gap, "g1", area: "old")], :all)

            :ok =
              a.d.trays.put(
                s,
                tray("k-1"),
                [tray_item(:gap, "g1", area: "new"), tray_item(:work, "w1")],
                [:work]
              )

            assert [%{area: "old"}] = a.d.trays.items(s, "k-1") |> Enum.filter(&(&1.type == :gap))
            assert length(a.d.trays.items(s, "k-1")) == 2
          end

          test "CT2 deletes a tray with its items" do
            a = adapters()
            s = a.d.scope
            :ok = a.d.trays.put(s, tray("k-1"), [tray_item(:gap, "g1")], :all)
            :ok = a.d.trays.put(s, tray("k-2"), [tray_item(:gap, "g2")], :all)

            :ok = a.d.trays.delete(s, "k-1")
            :ok = a.d.trays.delete(s, "k-none")

            assert a.d.trays.get(s, "k-1") == nil
            assert a.d.trays.items(s, "k-1") == []
            assert Enum.map(a.d.trays.items(s, "k-2"), & &1.id) == ["g2"]
          end

          test "CT2 counts the trays, the ones waiting and the items" do
            a = adapters()
            s = a.d.scope
            assert a.d.trays.stats(s) == %{trays: 0, waiting: 0, items: 0}

            :ok =
              a.d.trays.put(
                s,
                tray("k-1", ready: true),
                [tray_item(:gap, "g1"), tray_item(:work, "w1")],
                :all
              )

            :ok = a.d.trays.request(s, tray("k-2"))

            assert a.d.trays.stats(s) == %{trays: 2, waiting: 1, items: 2}
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        alias Tejente.Knowledge.Pending.Domain.Tray

        describe "TrayStore changes" do
          test "CT2 queues what changed, oldest first, up to the limit, and drops what was applied" do
            a = adapters()
            s = a.d.scope
            types = fn limit -> s |> a.d.trays.changes(limit) |> Enum.map(& &1.type) end
            assert types.(10) == []

            append(a, [event("event_1")])
            write(a, &a.d.trays.note(&1, "AccessRequested"))
            append(a, [event("event_2", type: "ClaimExpired")])

            assert types.(10) == ["ClaimPublished", "AccessRequested", "ClaimExpired"]
            assert types.(2) == ["ClaimPublished", "AccessRequested"]

            [first, second, third] = a.d.trays.changes(s, 10)
            assert Enum.all?([first, second, third], &is_integer(&1.seq))
            assert length(Enum.uniq_by([first, second, third], & &1.seq)) == 3

            :ok = a.d.trays.drop_changes(s, [])
            assert length(types.(10)) == 3

            :ok = a.d.trays.drop_changes(s, [third.seq])
            assert types.(10) == ["ClaimPublished", "AccessRequested"]

            :ok = a.d.trays.drop_changes(s, [first.seq, second.seq])
            assert types.(10) == []
          end

          test "CT2 measures how long the oldest change waits, 0 with none" do
            a = adapters()
            s = a.d.scope
            assert a.d.trays.lag(s) == 0

            write(a, &a.d.trays.note(&1, "AccessRequested"))
            assert a.d.trays.lag(s) == 0
          end

          test "CT2 runs the work under the lock of the tray and answers its result" do
            a = adapters()
            s = a.d.scope
            assert a.d.trays.lock(s, "k-1", fn -> :done end) == :done
            assert a.d.trays.lock(s, "k-1", fn -> a.d.trays.lock(s, "k-2", fn -> 7 end) end) == 7
          end

          test "CT2 lets one writer at a time into the tray of a key" do
            a = adapters()
            s = a.d.scope
            {:ok, trace} = Agent.start_link(fn -> [] end)

            hold = fn name ->
              a.d.trays.lock(s, "k-1", fn ->
                Agent.update(trace, &(&1 ++ ["#{name} in"]))
                Process.sleep(60)
                Agent.update(trace, &(&1 ++ ["#{name} out"]))
              end)
            end

            Task.await_many([Task.async(fn -> hold.("a") end), Task.async(fn -> hold.("b") end)])

            assert [first_in, first_out | _] = Agent.get(trace, & &1)

            assert String.split(first_in) |> List.first() ==
                     String.split(first_out) |> List.first()
          end

          test "CT2 PF12 says whether there is something for the process of the network to do" do
            a = adapters()
            s = a.d.scope
            waiting? = fn now -> a.d.trays.waiting?(s, now) end
            put = &(:ok = a.d.trays.put(s, tray("k-1", [ready: true] ++ &1), [], []))
            refute waiting?.(day(1))

            put.([])
            refute waiting?.(day(28))

            put.(due_at: day(5), verified_at: day(2))
            refute waiting?.(day(4))
            assert waiting?.(day(5))
            assert waiting?.(day(6))

            # past already when it was computed: nothing came due since
            put.(due_at: day(1), verified_at: day(2))
            refute waiting?.(day(6))

            put.(due_at: day(1))
            assert waiting?.(day(6))

            put.([])
            :ok = a.d.trays.mark_stale(s, "k-1")
            assert waiting?.(day(1))

            put.([])
            write(a, &a.d.trays.note(&1, "AccessRequested"))
            assert waiting?.(day(1))
            refute a.d.trays.waiting?(other_scope(a), day(1))
          end

          test "CT2 keeps the trays and their queue of each network apart" do
            a = adapters()
            s = a.d.scope
            other = other_scope(a)

            :ok = a.d.trays.put(s, tray("k-1", ready: true), [tray_item(:gap, "g1")], :all)
            write(a, &a.d.trays.note(&1, "AccessRequested"))

            assert a.d.trays.get(other, "k-1") == nil
            assert a.d.trays.list(other) == []
            assert a.d.trays.items(other, "k-1") == []
            assert a.d.trays.stats(other) == %{trays: 0, waiting: 0, items: 0}
            assert a.d.trays.changes(other, 10) == []

            :ok = a.d.trays.request(other, tray("k-1"))
            :ok = a.d.trays.delete(other, "k-1")
            assert %Tray{ready: true} = a.d.trays.get(s, "k-1")
            assert length(a.d.trays.items(s, "k-1")) == 1
            assert length(a.d.trays.changes(s, 10)) == 1
          end
        end
      end
    ]
  end
end
