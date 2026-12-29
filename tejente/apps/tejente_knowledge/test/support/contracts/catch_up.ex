defmodule Tejente.Knowledge.Test.Contracts.CatchUpContract do
  @moduledoc "What `catch_up` reads of the stores (SPRINT-146), the same on both adapters."

  defmacro __using__(_opts) do
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "catch_up reads" do
        # c1 changes its text twice, c2 moves, c3 is new, c4 does not change, c5 is a change proposal
        defp history_of_claims(a) do
          save_claims(a, [claim("c1"), claim("c2"), claim("c4"), claim("c6")])
          a.advance_days.(2)
          save_claims(a, [claim("c1", text: "Second", version: 2), claim("c6", tags: ["x"])])
          a.advance_days.(2)

          save_claims(a, [
            claim("c1", text: "Third", version: 3),
            claim("c2", area: "projects", visibility: "role:partner", version: 2),
            claim("c3", state: :proposed),
            claim("c3", state: :suspect),
            claim("c5", kind: :change, state: :proposed),
            claim("c7", kind: :move, state: :proposed)
          ])
        end

        # `settled`: up to when the states after `since` are given one by one
        defp changes(a, since, until \\ nil, settled \\ nil),
          do:
            a.d.claims.changes(a.d.scope, since, until, settled || since)
            |> Map.new(&{&1.id, &1})

        test "CH5 the claims saved since a date, as they were then and as they are" do
          a = adapters()
          history_of_claims(a)
          rows = changes(a, day(11))

          assert rows |> Map.keys() |> Enum.sort() == ~w(c1 c2 c3 c6)

          assert %{area: "regulations", visibility: "internal", now: now, before: before} =
                   rows["c1"]

          assert %{state: :active, area: "regulations", type: :fact} = now
          assert %{state: :active, area: "regulations", same_text?: false} = before
          assert DateTime.compare(rows["c1"].at, day(14)) == :eq

          # a move says the same, from somewhere else; who sees it today is told by the claim
          assert %{area: "projects", visibility: "role:partner", now: moved, before: from} =
                   rows["c2"]

          assert moved.area == "projects" and moved.visibility == "role:partner"
          assert from.area == "regulations" and from.same_text?

          # a new one has nothing before, and its first save says how it was born: of two saves of the
          # same instant, the later is how it is
          assert %{before: nil, first: %{state: :proposed, version: 1}} = rows["c3"]
          assert rows["c3"].now.state == :suspect
          assert rows["c1"][:first] == nil

          # tags are not what it states
          assert rows["c6"].before.same_text?
        end

        test "CH5 up to a date, as they were then; nothing saved, nothing answered" do
          a = adapters()
          history_of_claims(a)

          assert %{"c1" => row, "c6" => _} = rows = changes(a, day(11), day(13))
          assert Map.keys(rows) |> Enum.sort() == ~w(c1 c6)
          assert DateTime.compare(row.at, day(12)) == :eq
          assert changes(a, day(14)) == %{}
        end

        test "CH18 the states saved just after the date, one per instant, without texts" do
          a = adapters()
          history_of_claims(a)

          rows = changes(a, day(11), nil, day(14))
          assert [second, third] = rows["c1"].margin
          assert %{state: :active, area: "regulations", visibility: "internal"} = second
          assert DateTime.compare(second.at, day(12)) == :eq
          refute second.same_text?
          assert third.same_text? and DateTime.compare(third.at, day(14)) == :eq

          # of the saves of one instant only the last is a state the claim had
          assert [%{state: :suspect}] = rows["c3"].margin
          assert [%{area: "projects", visibility: "role:partner"}] = rows["c2"].margin

          assert [_] = changes(a, day(11), nil, day(13))["c1"].margin
          assert [_] = changes(a, day(11), day(13), day(14))["c1"].margin
          assert changes(a, day(11))["c1"].margin == []
        end

        test "CH19 the different states some claims had at some dates, each dated as its latest" do
          a = adapters()
          history_of_claims(a)
          at = &a.d.claims.states_at(a.d.scope, &1, &2)

          pairs = [{"c1", day(10)}, {"c1", day(13)}, {"c1", day(14)}, {"c2", day(12)}]
          states = at.(pairs, nil)

          # of c1, two saves said something else than it says now and were the same state but for that
          assert [was, is] = Enum.sort_by(states["c1"], & &1.at, DateTime)
          assert %{state: :active, area: "regulations", same_text?: false} = was
          assert DateTime.compare(was.at, day(12)) == :eq
          assert is.same_text? and DateTime.compare(is.at, day(14)) == :eq
          assert [%{area: "regulations", visibility: "internal"}] = states["c2"]

          # up to a date: what it says then is what it is compared with
          assert [%{same_text?: true}] =
                   at.([{"c1", day(14)}], day(12))["c1"]

          assert at.([{"c3", day(12)}], nil) == %{}
          assert at.([], nil) == %{}
        end

        test "CH18 snapshots of claims, each at its own date" do
          a = adapters()
          history_of_claims(a)
          of = &a.d.claims.snapshots_of(a.d.scope, &1)

          assert %{"c1" => %{text: "Second"}, "c3" => %{state: :suspect}} =
                   of.([{"c1", day(13)}, {"c3", day(14)}])

          assert of.([{"c3", day(12)}]) == %{}
          assert of.([]) == %{}
        end

        test "CH5 snapshots of some claims at a date, the latest without one" do
          a = adapters()
          history_of_claims(a)
          at = &a.d.claims.snapshots_at(a.d.scope, ["c1", "c3", "nope"], &1)

          assert %{"c1" => %{text: "Second"}} = snapshots = at.(day(13))
          assert Map.keys(snapshots) == ["c1"]
          assert at.(nil)["c1"].text == "Third"
          assert at.(nil)["c3"].state == :suspect
          assert a.d.claims.snapshots_at(a.d.scope, [], nil) == %{}
        end

        test "CH8 the events of some streams since a date, without the text they replaced" do
          a = adapters()

          append(a, [
            event("e1", type: "VersionApproved", data: %{previous_text: "Old", via_id: "k1"}),
            event("e2", type: "ClaimExpiryWarned"),
            event("e3", type: "ClaimArchived", stream: "claim:claim_2", data: %{reason: "Gone."}),
            event("e4", type: "ClaimArchived", at: day(1)),
            event("e5", type: "DisputeOpened", stream: "dispute:d1", data: %{claim: "claim_1"})
          ])

          types = ~w(VersionApproved ClaimArchived DisputeOpened)
          read = &a.d.events.changes_of(a.d.scope, &1, types, day(5))

          assert [first, second] = read.(["claim:claim_1", "dispute:d1"])
          assert %{id: "e1", stream: "claim:claim_1", data: %{via_id: "k1"}} = first
          refute Map.has_key?(first.data, :previous_text)
          assert second.id == "e5"
          assert [%{id: "e3", data: %{reason: "Gone."}}] = read.(["claim:claim_2"])
          assert read.([]) == []
        end

        test "CH8 the disputes of some claims, closed ones included" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.disputes.save(tx, dispute("d1", claim: "c1", against: nil, open: false))
            :ok = a.d.disputes.save(tx, dispute("d2", claim: "c2", against: "c3"))
            :ok = a.d.disputes.save(tx, dispute("d3", claim: "c9", against: nil))
          end)

          involving = &(a.d.disputes.involving(a.d.scope, &1) |> ids() |> Enum.sort())
          assert involving.(["c1", "c3"]) == ["d1", "d2"]
          assert involving.([]) == []
        end
      end
    end
  end
end
