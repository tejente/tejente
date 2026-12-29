defmodule Tejente.Knowledge.Test.Contracts.EventStoreContract do
  @moduledoc false

  # `head`, `read_after` and `recent`; `append`, `read` and `first_of` are in `PersistenceContract`. A position
  # is a sequence of the whole instance in Postgres and of the network in memory, so only its order is checked.
  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "EventStore positions" do
        test "CT6 pages the events by their position, which only grows, and gives the last one" do
          a = adapters()
          s = a.d.scope
          e = a.d.events
          assert e.head(s) == 0
          assert e.read_after(s, 0, 10) == []

          append(a, [event("event_3"), event("event_10")])
          append(a, [event("event_2"), event("event_1")])

          page = e.read_after(s, 0, 3)
          assert Enum.map(page, & &1.event.id) == ~w(event_3 event_10 event_2)
          positions = Enum.map(page, & &1.seq)
          assert positions == Enum.sort(Enum.uniq(positions))
          assert hd(page).event == event("event_3")

          assert [%{seq: last, event: %{id: "event_1"}}] =
                   e.read_after(s, List.last(positions), 3)

          assert last > List.last(positions)
          assert e.head(s) == last
          assert e.read_after(s, last, 3) == []
        end

        test "CT6 gives the newest events first, by type, date, actor and how they were made" do
          a = adapters()
          s = a.d.scope
          later = ~U[2026-12-12 10:00:00Z]

          append(a, [
            event("event_3", data: %{note: "x"}),
            event("event_10", type: "GapRegistered", actor: "marta", data: %{human: true}),
            event("event_2", at: later, stream: "claim:b", area: "projects"),
            event("event_1", at: later, data: %{human: false})
          ])

          recent = fn filter, limit ->
            a.d.events.recent(s, filter, limit) |> Enum.map(& &1.event.id)
          end

          assert recent.(%{}, 10) == ~w(event_1 event_2 event_10 event_3)
          assert recent.(%{}, 2) == ~w(event_1 event_2)
          assert recent.(%{types: ["GapRegistered"]}, 10) == ~w(event_10)
          assert recent.(%{types: []}, 10) == []
          assert recent.(%{from: later}, 10) == ~w(event_1 event_2)
          assert recent.(%{actor: "marta"}, 10) == ~w(event_10)
          # what carries the mark of a person is left out, whatever the mark says
          assert recent.(%{agent_made: true}, 10) == ~w(event_2 event_3)
          assert recent.(%{agent_made: false}, 10) == ~w(event_1 event_2 event_10 event_3)
          # of the filter of `read`, only the types and the start apply
          assert recent.(%{stream: "claim:b", area: "projects", until: at()}, 10) ==
                   ~w(event_1 event_2 event_10 event_3)

          [newest | _] = a.d.events.recent(s, %{}, 10)
          assert newest.seq == a.d.events.head(s)

          # one appended late with an older date is still the newest: the position orders, not the date
          append(a, [event("event_5", at: ~U[2026-12-01 10:00:00Z])])
          assert recent.(%{}, 2) == ~w(event_5 event_1)
        end

        test "CT6 holds one event of each id in a network, and discards a refused write" do
          a = adapters()
          s = a.d.scope
          append(a, [event("event_1")])
          head = a.d.events.head(s)

          assert_refused(a, "events_network_id_id_index", fn tx ->
            :ok = a.d.events.append(tx, [event("event_2"), event("event_1")])
          end)

          assert_refused(a, "events_network_id_id_index", fn tx ->
            :ok = a.d.events.append(tx, [event("event_3"), event("event_3")])
          end)

          assert read(a) |> ids() == ~w(event_1)
          assert a.d.events.head(s) == head
          assert [%{event: %{id: "event_1"}}] = a.d.events.recent(s, %{}, 10)
        end

        test "GA11 gives the newest events of each stream that carry one of the keys, in one read" do
          a = adapters()
          s = a.d.scope
          e = a.d.events
          gap = &[type: "GapRepeated", stream: "gap:" <> &1, data: &2]

          append(a, [
            event("event_1", gap.("a", %{context: "one"})),
            event("event_2", gap.("a", %{context: nil})),
            event("event_3", gap.("a", %{may_know: ["ana"]})),
            event("event_4", gap.("b", %{context: "two"})),
            event("event_5", gap.("a", %{context: "three", may_know: []})),
            event("event_6", gap.("c", %{context: "not asked for"})),
            event("event_7", type: "GapClosed", stream: "gap:b", data: %{context: "other"}),
            event("event_8", gap.("b", %{count: 2}))
          ])

          notes = fn streams, per ->
            e.notes_of(s, streams, ["GapRepeated"], [:context, :may_know], per)
            |> Enum.map(& &1.id)
          end

          assert notes.(["gap:a", "gap:b"], 10) == ~w(event_5 event_4 event_3 event_1)
          assert notes.(["gap:a", "gap:b"], 2) == ~w(event_5 event_4 event_3)
          assert notes.([], 10) == []
          assert notes.(["gap:nowhere"], 10) == []
          assert e.notes_of(other_scope(a), ["gap:a"], ["GapRepeated"], [:context], 10) == []
        end

        test "CT6 keeps the positions of each network apart" do
          a = adapters()
          s = a.d.scope
          e = a.d.events
          b = %{a | d: %{a.d | scope: other_scope(a)}}
          o = b.d.scope

          append(a, [event("event_1")])
          assert e.head(o) == 0
          assert e.read_after(o, 0, 10) == []
          assert e.recent(o, %{}, 10) == []

          head = e.head(s)
          append(b, [event("event_1", actor: "theirs"), event("event_2")])
          assert e.head(s) == head
          assert [%{event: %{actor: "luis"}}] = e.read_after(s, 0, 10)
          assert [%{event: %{actor: "luis"}}] = e.recent(s, %{}, 10)
          assert length(e.read_after(o, 0, 10)) == 2
        end
      end
    end
  end
end
