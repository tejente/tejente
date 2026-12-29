defmodule Tejente.Knowledge.Test.Contracts.DeliveryStoreContract do
  @moduledoc false

  # one contract, run against both adapters
  defmacro __using__(_opts) do
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      alias Tejente.Knowledge.ExternalSystems.Domain.Delivery

      describe "DeliveryStore" do
        defp dl_at(seconds), do: DateTime.add(~U[2026-12-10 10:00:00.000000Z], seconds)

        defp dl_system(a, id, fields \\ []) do
          endpoint = %Tejente.Knowledge.ExternalSystems.Domain.Endpoint{
            url: "https://hooks.example.com/" <> id,
            secret: "whsec_c2VjcmV0",
            areas: :all
          }

          system =
            struct!(
              %Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem{
                id: id,
                name: "name " <> id,
                created_by: "marta",
                created_at: dl_at(0),
                confirmed: endpoint
              },
              fields
            )

          write(a, &(:ok = a.d.external_systems.insert(&1, system)))
        end

        defp delivery(id, fields \\ []) do
          Delivery.new(
            Map.merge(
              %{
                id: id,
                system_id: "x1",
                case_id: "case_1",
                area: "projects",
                event_id: "event_" <> id,
                event: "case.started",
                stream: "case:case_1",
                number: 1,
                at: dl_at(0)
              },
              Map.new(fields)
            )
          )
        end

        defp queue(a, delivery), do: write(a, &(:ok = a.d.deliveries.enqueue(&1, delivery)))

        defp held(a, id), do: a.d.deliveries.get(a.d.scope, id)

        defp dl_claim(a, at, system \\ "x1"),
          do: write(a, &a.d.deliveries.claim(&1, system, dl_at(at), dl_at(at + 60)))

        defp seconds(%DateTime{} = at), do: DateTime.diff(at, dl_at(0))

        test "XN4 keeps a notice whole, once by system and event, and only for who may receive" do
          a = adapters()
          dl_system(a, "x1")
          dl_system(a, "off", disabled: true)
          dl_system(a, "new", confirmed: nil)

          queue(a, delivery("d1"))
          queue(a, delivery("d2", event_id: "event_d1"))
          queue(a, delivery("d3", system_id: "off"))
          queue(a, delivery("d4", system_id: "new"))
          queue(a, delivery("d5", number: 2))

          kept = held(a, "d1")

          assert %Delivery{
                   state: :waiting,
                   attempts: 0,
                   area: "projects",
                   event: "case.started",
                   stream: "case:case_1",
                   number: 1,
                   result: nil
                 } = kept

          assert seconds(kept.expires_at) == 48 * 3600
          assert held(a, "d2") == nil
          assert held(a, "d3") == nil
          assert held(a, "d4") == nil
          assert a.d.deliveries.recent(a.d.scope, "x1", 10) |> Enum.map(& &1.id) == ["d5", "d1"]
          assert a.d.deliveries.recent(a.d.scope, "x1", 1) |> Enum.map(& &1.id) == ["d5"]
        end

        test "XN4 numbers the notices of each case from 1" do
          a = adapters()
          next = fn id -> write(a, &a.d.deliveries.next_number(&1, id)) end

          assert Enum.map(["case_1", "case_1", "case_2", "case_1"], next) == [1, 2, 1, 3]
        end

        test "XN11 a claimed notice is held until its lease ends, counting each attempt" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1"))
          queue(a, delivery("d2", at: dl_at(5)))

          assert a.d.deliveries.due(a.d.scope, dl_at(-1)) == []
          assert a.d.deliveries.due(a.d.scope, dl_at(10)) == ["x1"]
          assert %{id: "d1", attempts: 1} = dl_claim(a, 10)
          assert %{id: "d2", attempts: 1} = dl_claim(a, 10)
          assert dl_claim(a, 10) == nil
          assert a.d.deliveries.due(a.d.scope, dl_at(20)) == []
          assert %{id: "d1", attempts: 2} = dl_claim(a, 80)
        end

        test "XN9 writes what became of a claim, unless the row moved on; delivered is always kept" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1"))
          first = dl_claim(a, 0)
          second = dl_claim(a, 100)
          failed = &Delivery.failed(&1, :http, 500, dl_at(101))

          write(a, &(:ok = a.d.deliveries.finish(&1, failed.(first))))
          assert held(a, "d1").result == nil

          write(a, &(:ok = a.d.deliveries.finish(&1, failed.(second))))
          assert %{result: :http, status: 500, attempts: 2, lease_until: nil} = held(a, "d1")

          write(a, &(:ok = a.d.deliveries.finish(&1, Delivery.delivered(first, 204, dl_at(102)))))
          assert %{state: :delivered, result: :delivered, status: 204} = held(a, "d1")
        end

        test "XN9 hurries what was already tried and waits, not what was never tried" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1"))
          queue(a, delivery("d2", at: dl_at(500)))
          claimed = dl_claim(a, 0)

          write(
            a,
            &(:ok = a.d.deliveries.finish(&1, Delivery.failed(claimed, :http, 500, dl_at(0))))
          )

          write(a, &(:ok = a.d.deliveries.hurry(&1, "x1", dl_at(1))))
          assert seconds(held(a, "d1").next_attempt_at) == 1
          assert seconds(held(a, "d2").next_attempt_at) == 500
        end

        test "XN9 hurries only what failed because the system was down" do
          a = adapters()
          dl_system(a, "x1")

          answers = [
            unreachable: nil,
            http: 500,
            http: 503,
            http: 429,
            http: 408,
            http: 400,
            http: 302,
            unreadable: nil,
            error: nil
          ]

          for {{result, status}, n} <- Enum.with_index(answers) do
            queue(a, delivery("d#{n}"))
            claimed = dl_claim(a, 0)
            failed = Delivery.failed(claimed, result, status, dl_at(0))
            write(a, &(:ok = a.d.deliveries.finish(&1, failed)))
          end

          write(a, &(:ok = a.d.deliveries.hurry(&1, "x1", dl_at(1))))

          hurried =
            for {answer, n} <- Enum.with_index(answers),
                seconds(held(a, "d#{n}").next_attempt_at) == 1,
                do: answer

          assert hurried == Enum.take(answers, 5)
        end

        test "XN11 what was never tried is claimed before what was, however long that one waited" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1"))
          claimed = dl_claim(a, 0)
          failed = Delivery.failed(claimed, :http, 400, dl_at(0))
          write(a, &(:ok = a.d.deliveries.finish(&1, failed)))
          queue(a, delivery("d2", at: dl_at(500)))

          assert %{id: "d2"} = dl_claim(a, 600)
          assert %{id: "d1"} = dl_claim(a, 600)
        end

        test "XN10 drops what waits: all of a system, or what is outside the areas kept" do
          a = adapters()
          dl_system(a, "x1")
          dl_system(a, "x2")
          queue(a, delivery("d1"))
          queue(a, delivery("d2", area: "regulations"))
          queue(a, delivery("d3", system_id: "x2"))

          drop =
            &write(a, fn tx -> :ok = a.d.deliveries.drop_waiting(tx, "x1", &1, &2, dl_at(9)) end)

          drop.(["projects"], :area)
          assert %{state: :waiting} = held(a, "d1")
          assert %{state: :dropped, result: :area} = held(a, "d2")

          drop.(:none, :disabled)
          assert %{state: :dropped, result: :disabled} = held(a, "d1")
          assert %{state: :dropped, result: :area} = held(a, "d2")
          assert %{state: :waiting} = held(a, "d3")
        end

        test "XN9 XN13 expires what nobody holds, saves as written and purges what no longer waits" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1"))
          queue(a, delivery("d2"))
          end_at = 48 * 3600
          claimed = dl_claim(a, end_at - 10)

          write(a, &(:ok = a.d.deliveries.expire(&1, dl_at(end_at))))
          assert %{state: :waiting} = held(a, claimed.id)
          [other] = ["d1", "d2"] -- [claimed.id]
          assert %{state: :dropped, result: :expired} = held(a, other)

          again = Delivery.again(held(a, other), dl_at(end_at))
          write(a, &(:ok = a.d.deliveries.save(&1, again)))
          assert %{state: :waiting, attempts: 0, result: nil, finished_at: nil} = held(a, other)

          write(a, &(:ok = a.d.deliveries.purge(&1, dl_at(1))))
          assert held(a, other) != nil

          write(
            a,
            &(:ok = a.d.deliveries.drop_waiting(&1, "x1", :none, :disabled, dl_at(end_at)))
          )

          write(a, &(:ok = a.d.deliveries.purge(&1, dl_at(0))))
          assert held(a, other) != nil
          write(a, &(:ok = a.d.deliveries.purge(&1, dl_at(1))))
          assert a.d.deliveries.recent(a.d.scope, "x1", 10) == []
        end

        test "XN12 says which systems failed at their last answered attempt" do
          a = adapters()
          dl_system(a, "x1")
          dl_system(a, "x2")
          queue(a, delivery("d1"))
          queue(a, delivery("d2", at: dl_at(1)))
          queue(a, delivery("d3", system_id: "x2"))

          settle = fn claimed, how ->
            write(a, &(:ok = a.d.deliveries.finish(&1, how.(claimed))))
          end

          assert a.d.deliveries.failing(a.d.scope) == []
          settle.(dl_claim(a, 2), &Delivery.failed(&1, :unreachable, nil, dl_at(2)))
          settle.(dl_claim(a, 2, "x2"), &Delivery.delivered(&1, 200, dl_at(2)))
          assert a.d.deliveries.failing(a.d.scope) == ["x1"]

          settle.(dl_claim(a, 3), &Delivery.delivered(&1, 200, dl_at(3)))
          assert a.d.deliveries.failing(a.d.scope) == []
        end

        # queues one notice, then another that a failure inside `isolated` takes back
        test "XP9 keeps the phase of a notice; finish does not undo the end of its code" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1", event_id: "e1"))
          queue(a, delivery("d2", work_id: "work_1", visit: 1, at: dl_at(1)))

          assert write(a, &a.d.deliveries.attach(&1, "x1", "e1", "work_2", 2))
          refute write(a, &a.d.deliveries.attach(&1, "x1", "nope", "work_2", 2))
          assert %{work_id: "work_2", visit: 2, generation: 0} = held(a, "d1")

          claimed = dl_claim(a, 10)
          write(a, &(:ok = a.d.deliveries.end_codes(&1, {:work, claimed.work_id}, dl_at(11))))

          done = %{claimed | state: :delivered, first_delivered_at: dl_at(12)}
          write(a, &(:ok = a.d.deliveries.finish(&1, done)))
          found = held(a, claimed.id)
          assert seconds(found.first_delivered_at) == 12
          assert seconds(found.code_ended_at) == 11

          again = %{found | generation: 1, first_delivered_at: nil, code_ended_at: nil}
          write(a, &(:ok = a.d.deliveries.save(&1, again)))

          assert %{generation: 1, first_delivered_at: nil, code_ended_at: nil} =
                   held(a, claimed.id)
        end

        test "XP9 ends the codes of a system, only outside the areas kept" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1", work_id: "work_1", visit: 1))
          queue(a, delivery("d2", area: "regulations", work_id: "work_2", visit: 1))
          queue(a, delivery("d3"))

          write(
            a,
            &(:ok =
                a.d.deliveries.end_codes(&1, {:system, "x1", ["regulations"]}, dl_at(5)))
          )

          assert held(a, "d1").code_ended_at
          refute held(a, "d2").code_ended_at
          refute held(a, "d3").code_ended_at
        end

        test "XP11 lists what will bring no answer and marks it once by generation" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1", work_id: "work_1", visit: 1))
          queue(a, delivery("d2", work_id: "work_2", visit: 1, at: dl_at(1)))
          queue(a, delivery("d3", at: dl_at(2)))

          delivered = %{
            held(a, "d1")
            | state: :delivered,
              attempts: 1,
              first_delivered_at: dl_at(3)
          }

          write(a, &(:ok = a.d.deliveries.save(&1, delivered)))
          assert a.d.deliveries.unanswered(a.d.scope, dl_at(100)) == []
          assert a.d.deliveries.of_work(a.d.scope, "work_2").id == "d2"
          assert a.d.deliveries.of_work(a.d.scope, "work_9") == nil

          week = 7 * 86_400
          assert [%{id: "d1"}] = a.d.deliveries.unanswered(a.d.scope, dl_at(3 + week))

          row = held(a, "d1")
          refute write(a, &a.d.deliveries.handed_off(&1, %{row | generation: 9}, dl_at(4)))
          assert write(a, &a.d.deliveries.handed_off(&1, row, dl_at(4)))
          refute write(a, &a.d.deliveries.handed_off(&1, row, dl_at(5)))

          write(a, &(:ok = a.d.deliveries.drop_waiting(&1, "x1", :none, :disabled, dl_at(6))))
          assert [%{id: "d2"}] = a.d.deliveries.unanswered(a.d.scope, dl_at(3 + week))
          # never sent again: its row has no generation of its own
          assert write(a, &a.d.deliveries.handed_off(&1, held(a, "d2"), dl_at(6)))

          queue(a, delivery("d4", work_id: "work_4", visit: 1, at: dl_at(6)))
          write(a, &(:ok = a.d.deliveries.end_codes(&1, {:work, "work_4"}, dl_at(7))))
          assert a.d.deliveries.unanswered(a.d.scope, dl_at(3 + week)) == []
        end

        test "XP9 the code of a phase is signed the same way for the same material only" do
          a = adapters()
          mac = a.d.phase_signer.mac("acme\0extsys_1")

          assert mac == a.d.phase_signer.mac("acme\0extsys_1")
          assert mac != a.d.phase_signer.mac("acme\0extsys_2")
          assert byte_size(mac) == 32
        end

        test "XP13 XN13 keeps a phase notice while its code may live or its owner was not told" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1", work_id: "work_1", visit: 1))
          queue(a, delivery("d2", work_id: "work_2", visit: 1))

          day = 86_400
          later = dl_at(31 * day)
          delivered = %{held(a, "d1") | state: :delivered, first_delivered_at: dl_at(1)}
          write(a, &(:ok = a.d.deliveries.save(&1, delivered)))

          write(a, &(:ok = a.d.deliveries.purge(&1, later)))
          assert held(a, "d1"), "nobody was told of it yet"

          assert write(a, &a.d.deliveries.handed_off(&1, held(a, "d1"), dl_at(8 * day)))

          # asked again on day 29: what the resend renews counts, not when it was first queued
          again = Delivery.again(held(a, "d1"), dl_at(29 * day))
          dropped = %{again | state: :dropped, result: :expired}
          write(a, &(:ok = a.d.deliveries.save(&1, dropped)))
          write(a, &(:ok = a.d.deliveries.purge(&1, dl_at(1 * day))))
          assert held(a, "d1"), "the resend has not been told of"

          assert write(a, &a.d.deliveries.handed_off(&1, held(a, "d1"), dl_at(31 * day)))
          write(a, &(:ok = a.d.deliveries.purge(&1, dl_at(1 * day))))
          assert held(a, "d1"), "its new 48 hours are not 30 days old"

          write(a, &(:ok = a.d.deliveries.purge(&1, dl_at(32 * day))))
          assert held(a, "d1") == nil
          assert held(a, "d2"), "it still waits"
        end

        test "XP11 what could not be told waits and lets the others pass" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1", work_id: "work_1", visit: 1))
          queue(a, delivery("d2", work_id: "work_2", visit: 1, at: dl_at(1)))
          write(a, &(:ok = a.d.deliveries.drop_waiting(&1, "x1", :none, :disabled, dl_at(2))))

          write(a, &(:ok = a.d.deliveries.postpone(&1, held(a, "d1"), dl_at(100))))
          assert [%{id: "d2"}] = a.d.deliveries.unanswered(a.d.scope, dl_at(10))

          # the ones never tried go first, and it comes back
          assert [%{id: "d2"}, %{id: "d1"}] = a.d.deliveries.unanswered(a.d.scope, dl_at(100))
        end

        test "XP3 queues again the phase notices delivered with no time of first delivery" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1", work_id: "work_1", visit: 1))
          queue(a, delivery("d2", work_id: "work_2", visit: 1))
          queue(a, delivery("d3"))

          for {id, first} <- [{"d1", nil}, {"d2", dl_at(1)}, {"d3", nil}] do
            row = %{held(a, id) | state: :delivered, attempts: 1, first_delivered_at: first}
            write(a, &(:ok = a.d.deliveries.save(&1, row)))
          end

          write(a, &(:ok = a.d.deliveries.requeue_unlinked(&1, dl_at(100))))

          assert %{state: :waiting, attempts: 0} = found = held(a, "d1")
          assert seconds(found.next_attempt_at) == 100
          assert held(a, "d2").state == :delivered
          assert held(a, "d3").state == :delivered
        end

        defp dl_half_queued(a, tx) do
          :ok = a.d.deliveries.enqueue(tx, delivery("d1"))

          a.d.deliveries.isolated(tx, "ref_1", fn ->
            :ok = a.d.deliveries.enqueue(tx, delivery("d2"))
            raise "Secret client"
          end)
        end

        test "XN5 a failure inside isolated undoes only what it wrote" do
          a = adapters()
          dl_system(a, "x1")

          log =
            ExUnit.CaptureLog.capture_log(fn ->
              write(a, &(:ok = dl_half_queued(a, &1)))
            end)

          assert held(a, "d1") != nil
          assert held(a, "d2") == nil
          assert log =~ "ref_1"
          refute log =~ "Secret client"
        end

        test "XN4 tells what the version of a case notifies, by the case, its version or a work" do
          a = adapters()
          notifies = [%{system: "x1", events: [%{event: "case.started", phases: nil}]}]

          c = %Tejente.Knowledge.Cases.Domain.Case{
            id: "case_1",
            area: "projects",
            workflow_id: "f1",
            version_id: "v1",
            version: 1,
            name: "Acme",
            author: "marta",
            created_at: dl_at(0),
            updated_at: dl_at(0)
          }

          work = %Tejente.Knowledge.Work.Domain.Work{
            id: "work_1",
            area: "projects",
            title: "Analyse",
            author: "marta",
            created_at: dl_at(0),
            updated_at: dl_at(0),
            case_id: "case_1",
            phase: "draft",
            visit: 1
          }

          write(a, fn tx ->
            :ok = a.d.workflows.save_version(tx, workflow_version("v1", notifies: notifies))
            :ok = a.d.workflows.save_version(tx, workflow_version("v2", workflow_id: "f2"))
            :ok = a.d.cases.save(tx, c)
            :ok = a.d.cases.save(tx, %{c | id: "case_2", version_id: "v2", workflow_id: "f2"})
            :ok = a.d.work.save(tx, work)
            :ok = a.d.work.save(tx, %{work | id: "work_2", case_id: nil, phase: nil, visit: nil})
          end)

          told = fn source -> write(a, &a.d.deliveries.notifying(&1, source)) end
          expected = %{case_id: "case_1", area: "projects", notifies: notifies}

          assert told.({:version, "v1", "case_1", "projects"}) == expected
          assert told.({:case, "case_1"}) == expected
          assert told.({:work, "work_1"}) == Map.put(expected, :phase, "draft")
          assert told.({:version, "v2", "case_2", "projects"}) == nil
          assert told.({:case, "case_2"}) == nil
          assert told.({:case, "nope"}) == nil
          assert told.({:work, "work_2"}) == nil
        end

        test "XN13 keeps the notices of each network apart" do
          a = adapters()
          dl_system(a, "x1")
          queue(a, delivery("d1"))
          other = other_scope(a)

          assert a.d.deliveries.get(other, "d1") == nil
          assert a.d.deliveries.recent(other, "x1", 10) == []
          assert a.d.deliveries.due(other, dl_at(10)) == []
          assert a.d.deliveries.failing(other) == []
        end
      end
    end
  end
end
