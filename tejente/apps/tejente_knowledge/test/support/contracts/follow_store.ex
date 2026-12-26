defmodule Tejente.Knowledge.Test.Contracts.FollowStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      alias Tejente.Knowledge.Follows.Domain.Follow

      defp follow(id, fields \\ []) do
        struct!(
          Follow,
          Keyword.merge(
            [
              id: id,
              recipient: "pedro",
              workflow_id: "workflow_1",
              area: "regulations",
              events: [%{event: "case.advanced", phases: ["Draft"]}],
              created_at: day(1),
              updated_at: day(1)
            ],
            fields
          )
        )
      end

      defp mail(follow_id, event_id, fields \\ []) do
        Map.merge(
          %{
            follow_id: follow_id,
            recipient: "pedro",
            event_id: event_id,
            queued_at: day(2),
            data: %{name: "case.advanced", phase: "Draft", at: day(2)}
          },
          Map.new(fields)
        )
      end

      defp waiting_ids(a, who \\ "pedro", limit \\ 10),
        do: a.d.follows.waiting(a.d.scope, who, limit) |> Enum.map(& &1.event_id)

      describe "FollowStore" do
        test "WF40 gives back the follow it was given, by id, by person and workflow and by area" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.follows.save(tx, follow("f2", workflow_id: "workflow_2"))
            :ok = a.d.follows.save(tx, follow("f1"))
            :ok = a.d.follows.save(tx, follow("f3", recipient: "marta", area: "projects"))
          end)

          assert same_instants(a.d.follows.get(a.d.scope, "f1")) == same_instants(follow("f1"))
          assert a.d.follows.get(a.d.scope, "nope") == nil
          assert a.d.follows.find(a.d.scope, "pedro", "workflow_1").id == "f1"
          assert a.d.follows.find(a.d.scope, "pedro", "workflow_9") == nil
          assert ids(a.d.follows.for_recipient(a.d.scope, "pedro")) == ~w(f2 f1)
          assert ids(a.d.follows.for_area(a.d.scope, "regulations")) == ~w(f2 f1)
          assert ids(a.d.follows.all(a.d.scope)) == ~w(f2 f1 f3)

          write(
            a,
            &(:ok = a.d.follows.save(&1, follow("f2", workflow_id: "workflow_2", events: [])))
          )

          assert ids(a.d.follows.all(a.d.scope)) == ~w(f2 f1 f3)
          assert a.d.follows.get(a.d.scope, "f2").events == []
        end

        test "WF41 keeps one row by follow and event, and marks each on its own" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.follows.enqueue(tx, mail("f1", "e1"))
            :ok = a.d.follows.enqueue(tx, mail("f1", "e1", data: %{name: "other"}))
            :ok = a.d.follows.enqueue(tx, mail("f1", "e2"))
            :ok = a.d.follows.enqueue(tx, mail("f2", "e1", recipient: "marta"))
          end)

          assert [first, _] = a.d.follows.waiting(a.d.scope, "pedro", 10)
          assert first.follow_id == "f1"
          assert first.data.name == "case.advanced"
          assert waiting_ids(a) == ~w(e1 e2)
          assert waiting_ids(a, "pedro", 1) == ~w(e1)
          assert a.d.follows.waiting_recipients(a.d.scope, 10, day(1), 30) == ~w(pedro marta)
          assert a.d.follows.waiting?(a.d.scope, "f1")

          write(a, &(:ok = a.d.follows.mark_sent(&1, [first.seq], day(3))))
          assert waiting_ids(a) == ~w(e2)

          # one that was tried goes behind the ones that were not
          [second] = a.d.follows.waiting(a.d.scope, "pedro", 10)
          write(a, &(:ok = a.d.follows.mark_tried(&1, [second.seq], day(3))))
          assert a.d.follows.waiting_recipients(a.d.scope, 10, day(1), 30) == ~w(marta pedro)
          assert a.d.follows.waiting_recipients(a.d.scope, 1, day(1), 30) == ~w(marta)

          write(a, &(:ok = a.d.follows.drop(&1, [second.seq])))
          assert waiting_ids(a) == []
          refute a.d.follows.waiting?(a.d.scope, "f1")
        end

        test "WF44 purges what was queued before an instant, sent or not" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.follows.enqueue(tx, mail("f1", "old", queued_at: day(1)))
            :ok = a.d.follows.enqueue(tx, mail("f1", "edge", queued_at: day(3)))
            :ok = a.d.follows.enqueue(tx, mail("f1", "new", queued_at: day(4)))
          end)

          write(a, &(:ok = a.d.follows.purge(&1, day(3))))
          assert waiting_ids(a) == ~w(new)
        end

        test "WF46 removes a follow with its queue, and every one of a person" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.follows.save(tx, follow("f1"))
            :ok = a.d.follows.save(tx, follow("f2", workflow_id: "workflow_2"))
            :ok = a.d.follows.save(tx, follow("f3", recipient: "marta"))
            :ok = a.d.follows.enqueue(tx, mail("f1", "e1"))
            :ok = a.d.follows.enqueue(tx, mail("f2", "e1"))
            :ok = a.d.follows.enqueue(tx, mail("f3", "e1", recipient: "marta"))
          end)

          write(a, &(:ok = a.d.follows.remove(&1, "f1")))
          assert ids(a.d.follows.all(a.d.scope)) == ~w(f2 f3)
          assert a.d.follows.waiting(a.d.scope, "pedro", 10) |> Enum.map(& &1.follow_id) == ~w(f2)

          write(a, &(:ok = a.d.follows.remove_for_recipient(&1, "pedro")))
          assert ids(a.d.follows.all(a.d.scope)) == ~w(f3)
          assert waiting_ids(a) == []
          assert waiting_ids(a, "marta") == ~w(e1)
        end

        test "WF51 gives the waiting items least recently tried first, before the limit" do
          a = adapters()
          ids = for n <- 1..105, do: "e#{n}"

          write(a, fn tx ->
            Enum.each(ids, &(:ok = a.d.follows.enqueue(tx, mail("f1", &1))))
          end)

          seq = Map.new(a.d.follows.waiting(a.d.scope, "pedro", 200), &{&1.event_id, &1.seq})

          write(a, fn tx ->
            :ok = a.d.follows.mark_tried(tx, Enum.map(~w(e1 e2 e3), &seq[&1]), day(5))
            :ok = a.d.follows.mark_tried(tx, [seq["e4"]], day(4))
          end)

          untried = Enum.drop(ids, 4)
          assert waiting_ids(a, "pedro", 200) == untried ++ ~w(e4 e1 e2 e3)
          assert waiting_ids(a, "pedro", 100) == Enum.take(untried, 100)

          assert [%{tried_at: nil}] = a.d.follows.waiting(a.d.scope, "pedro", 1)
        end

        test "WF51 leaves out of the recipients who waits for the hour" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.follows.enqueue(tx, mail("f1", "e1"))
            :ok = a.d.follows.enqueue(tx, mail("f2", "e2", recipient: "marta"))
            :ok = a.d.follows.record_mail(tx, "pedro", day(5), false)
          end)

          recipients = &a.d.follows.waiting_recipients(a.d.scope, 1, day(&1), &2)
          # at the limit, with the grouped mail still to go
          assert recipients.(4, 1) == ~w(pedro)
          write(a, &(:ok = a.d.follows.record_mail(&1, "pedro", day(6), true)))
          assert recipients.(4, 2) == ~w(marta)
          assert recipients.(4, 3) == ~w(pedro)
          # the mails of before the window count for nothing
          assert recipients.(6, 2) == ~w(pedro)
        end

        test "WF49 gives back the own title and body of an event" do
          a = adapters()

          events = [%{event: "case.blocked", phases: nil, title: "URGENT", body: "{{reason}}"}]
          write(a, &(:ok = a.d.follows.save(&1, follow("f1", events: events))))

          assert a.d.follows.get(a.d.scope, "f1").events == events
        end

        test "WF51 counts the mails sent to a person, which outlive their subscriptions" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.follows.save(tx, follow("f1"))
            :ok = a.d.follows.record_mail(tx, "pedro", day(2), false)
            :ok = a.d.follows.record_mail(tx, "pedro", day(4), false)
            :ok = a.d.follows.record_mail(tx, "pedro", day(4), true)
            :ok = a.d.follows.record_mail(tx, "marta", day(4), false)
          end)

          since = &Enum.sort(a.d.follows.mails_since(a.d.scope, "pedro", &1))
          assert since.(day(2)) == [false, true]
          assert since.(day(1)) == [false, false, true]

          write(a, &(:ok = a.d.follows.remove(&1, "f1")))
          assert since.(day(1)) == [false, false, true]

          write(a, &(:ok = a.d.follows.purge(&1, day(2))))
          assert since.(day(1)) == [false, true]

          write(a, &(:ok = a.d.follows.remove_for_recipient(&1, "pedro")))
          assert since.(day(1)) == []
          assert [false] = a.d.follows.mails_since(a.d.scope, "marta", day(1))
        end

        test "WF41 a transaction that rolls back leaves no follow and no queued row" do
          a = adapters()

          assert_raise RuntimeError, fn ->
            write(a, fn tx ->
              :ok = a.d.follows.save(tx, follow("f1"))
              :ok = a.d.follows.enqueue(tx, mail("f1", "e1"))
              raise "no"
            end)
          end

          assert a.d.follows.all(a.d.scope) == []
          assert waiting_ids(a) == []
        end

        test "WF41 an error inside `isolated` undoes what it wrote and lets the rest go on" do
          a = adapters()

          write(a, fn tx ->
            :ok =
              a.d.follows.isolated(tx, "CaseStarted event_1 in acme", fn ->
                :ok = a.d.follows.save(tx, follow("f2"))
                raise "broken"
              end)

            :ok = a.d.follows.save(tx, follow("f1"))
          end)

          assert ids(a.d.follows.all(a.d.scope)) == ~w(f1)
        end
      end
    end
  end
end
