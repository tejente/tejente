defmodule Tejente.Knowledge.ListPendingTest do
  # DQ1, DQ2: one list of what waits for the member's decision (the web's review queue).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Search.Application.ListPending
  alias Tejente.Knowledge.Test.InMemory.Clock

  @area "building-solutions"

  defp list(w, actor \\ "ana", cmd \\ %{}) do
    {:ok, result} = ListPending.run(w.d, actor, cmd)
    result
  end

  defp texts(result), do: Enum.map(result.items, & &1.text)

  defp propose(w, text, fields \\ []) do
    {:ok, r} =
      Propose.run(w.d, "pedro", cmd(Keyword.merge([area: @area, text: text], fields)))

    r.claim_id
  end

  defp dispute(w, claim, reason) do
    {:ok, r} =
      Dispute.run(w.d, "pedro", %{request_id: req(), id: claim, type: :doubtful, reason: reason})

    r.dispute_id
  end

  defp ask(w, question) do
    {:ok, r} =
      ReportGap.run(w.d, "pedro", %{
        request_id: req(),
        question: question,
        suggested_area: @area
      })

    r.gap_id
  end

  defp as_agent(%{d: d} = w) do
    caller = %{actor: "pedro", api_key_id: "key_1", api_key_name: "Claude laptop"}
    %{w | d: %{d | scope: %{d.scope | caller: caller}}}
  end

  # One of each: a new proposal, a change, a dispute, a gap and a claim about to expire.
  defp seeded do
    w = setup()
    wool = active_claim(w, area: @area, text: "Ventilated facades use 8 cm of mineral wool.")
    epdm = active_claim(w, area: @area, text: "Flat roofs are waterproofed with EPDM.")
    soon = active_claim(w, area: @area, text: "Scaffolds are inspected every week.")

    :ok = expire_in(w, soon, 5)

    change =
      propose(w, "Ventilated facades use 12 cm of mineral wool.", type: :change, about: wool)

    new = propose(w, "Anchors are stainless steel A4.")
    disputed = dispute(w, epdm, "The supplier changed last month.")
    gap = ask(w, "Who signs the handover certificate?")
    %{w: w, wool: wool, change: change, new: new, dispute: disputed, gap: gap, soon: soon}
  end

  defp expire_in(w, id, days) do
    claim = claim(w, id)
    until = DateTime.add(w.d.clock.now(w.d.scope), days * 86_400, :second)
    w.d.claims.save(tx(w.d), %{claim | valid_until: until})
  end

  test "DQ1 every kind of pending item is in one list, with a count per type" do
    %{w: w} = s = seeded()
    result = list(w)

    assert result.total == 5
    assert result.counts == %{proposals: 2, disputes: 1, gaps: 1, expiry: 1}

    by_id = Map.new(result.items, &{&1.id, &1.type})

    assert by_id == %{
             s.change => :change,
             s.new => :new,
             s.dispute => :dispute,
             s.gap => :gap,
             s.soon => :expiry
           }
  end

  test "DQ1 someone who decides nothing there sees nothing and counts nothing" do
    %{w: w} = seeded()
    result = list(w, "pedro")

    assert result.items == []
    assert result.total == 0
    assert result.counts == %{proposals: 0, disputes: 0, gaps: 0, expiry: 0}
  end

  test "DQ1 decided items leave the list" do
    %{w: w, new: new} = seeded()
    {:ok, _} = Decide.run(w.d, "ana", %{request_id: req(), ids: [new], action: :approve})

    refute new in Enum.map(list(w).items, & &1.id)
    assert list(w).total == 4
  end

  test "DQ1 pages of the asked size with no repeats or omissions, decided items in between" do
    w = setup()
    ids = for i <- 1..7, do: propose(w, "Rule number #{i} of the site.")

    first = list(w, "ana", %{limit: 3})
    assert first.total == 7
    assert length(first.items) == 3

    decided = hd(first.items).id
    {:ok, _} = Decide.run(w.d, "ana", %{request_id: req(), ids: [decided], action: :approve})

    second = list(w, "ana", %{limit: 3, cursor: first.next_cursor})
    third = list(w, "ana", %{limit: 3, cursor: second.next_cursor})
    refute third.next_cursor

    seen = Enum.flat_map([first, second, third], fn p -> Enum.map(p.items, & &1.id) end)
    assert Enum.sort(seen) == Enum.sort(ids)
  end

  test "DQ1 a cursor that cannot be read and a limit out of range are refused" do
    w = setup()

    assert {:error, %{code: :invalid_cursor}} = ListPending.run(w.d, "ana", %{cursor: "nope"})
    assert {:error, %{code: :invalid_input}} = ListPending.run(w.d, "ana", %{limit: 0})
  end

  test "DQ1 counting alone answers the totals without items" do
    %{w: w} = seeded()
    result = list(w, "ana", %{count_only: true})

    assert result.total == 5
    assert result.items == []
  end

  test "DQ2 filters by type and by area" do
    %{w: w} = seeded()

    assert Enum.map(list(w, "ana", %{kind: :disputes}).items, & &1.type) == [:dispute]
    assert list(w, "ana", %{kind: :proposals}).total == 2
    assert list(w, "ana", %{area: @area}).total == 5
    assert list(w, "ana", %{area: "regulations"}).total == 0
    # the counters stay those of everything pending
    assert list(w, "ana", %{kind: :disputes}).counts.proposals == 2
  end

  test "DQ2 filters by who brought it: an agent, a person or the network" do
    w = setup()
    propose(w, "Anchors are stainless steel A4.")
    propose(as_agent(w), "Scaffolds are inspected every week.")
    ask(w, "Who signs the handover certificate?")

    assert texts(list(w, "ana", %{origin: :agent})) == ["Scaffolds are inspected every week."]
    assert texts(list(w, "ana", %{origin: :person})) == ["Anchors are stainless steel A4."]
    assert texts(list(w, "ana", %{origin: :network})) == ["Who signs the handover certificate?"]

    [agents] = list(w, "ana", %{origin: :agent}).items
    assert agents.via == "Claude laptop"
    assert agents.who == "pedro"
  end

  test "DQ2 the window: escalating soon, and waiting more than seven days" do
    w = setup()
    epdm = active_claim(w, area: @area, text: "Flat roofs are waterproofed with EPDM.")
    dispute(w, epdm, "Changed.")
    propose(w, "Anchors are stainless steel A4.")

    assert list(w, "ana", %{window: :in_2d}).total == 0
    assert list(w, "ana", %{window: :waiting_7d}).total == 0

    # the area escalates after the default P14D
    Clock.advance_days(w.env, 13)

    assert Enum.map(list(w, "ana", %{window: :in_2d}).items, & &1.type) == [:dispute]
    assert list(w, "ana", %{window: :waiting_7d}).total == 2
  end

  test "DQ2 keywords: every word, ignoring case and accents, over what one reads" do
    %{w: w} = seeded()

    assert list(w, "ana", %{text: "MINERAL wool"}).total == 1
    # the reason of a dispute, and the statement a change replaces
    assert texts(list(w, "ana", %{text: "supplier"})) == [
             "Flat roofs are waterproofed with EPDM."
           ]

    assert list(w, "ana", %{text: "8 cm"}).total == 1
    # who brings it, by the name the edge knows
    assert list(w, "ana", %{text: "peter", names: %{"pedro" => "Péter Gil"}}).total == 3
  end

  test "DQ2 sorts by impact, by deadline and by age" do
    w = setup()
    propose(w, "First, the oldest one.")
    Clock.advance_days(w.env, 1)
    base = active_claim(w, area: @area, text: "Flat roofs are waterproofed with EPDM.")
    top = active_claim(w, area: @area, text: "Gutters drain the roof.")
    :ok = w.d.graph.add(tx(w.d), %{from: top, to: base, type: :depends_on})
    propose(w, "Flat roofs use two layers.", type: :change, about: base)
    Clock.advance_days(w.env, 1)
    soon = active_claim(w, area: @area, text: "Scaffolds are inspected every week.")
    :ok = expire_in(w, soon, 1)

    assert texts(list(w)) == [
             "Scaffolds are inspected every week.",
             "Flat roofs use two layers.",
             "First, the oldest one."
           ]

    assert hd(texts(list(w, "ana", %{sort: :deadline}))) == "Scaffolds are inspected every week."
    assert hd(texts(list(w, "ana", %{sort: :age}))) == "First, the oldest one."
    assert Enum.at(list(w).items, 1).dependents == 1
  end

  test "DQ3 each item says what is needed to decide it in place" do
    %{w: w, change: change, new: new, dispute: dispute} = seeded()
    items = Map.new(list(w).items, &{&1.id, &1})

    assert items[change].current_text == "Ventilated facades use 8 cm of mineral wool."
    assert items[change].bulk? == false
    assert items[new].bulk? == true
    assert items[dispute].reasons == ["The supplier changed last month."]
    assert items[dispute].escalates_at
    assert items[dispute].at
  end

  test "DI7 a duplicate says that its other claim is archived, only to whoever sees that claim" do
    for {visibility, told} <- [{"internal", true}, {"role:auditor", false}] do
      w = setup()
      copy = active_claim(w, area: @area, text: "Cranes stop at 70 km/h.")
      # in an area of another owner, who sees everything in it
      other = active_claim(w, area: "regulations", text: "Cranes stop with wind over 70 km/h.")

      {:ok, %{dispute_id: duplicate}} =
        Dispute.run(w.d, "pedro", %{
          request_id: req(),
          id: copy,
          type: :duplicate,
          against: other,
          reason: "They say the same."
        })

      gone? = fn ->
        [item] = Enum.filter(list(w).items, &(&1.id == duplicate))
        item.against_archived?
      end

      :ok = w.d.claims.save(tx(w.d), %{claim(w, other) | visibility: visibility})
      refute gone?.()
      :ok = w.d.claims.save(tx(w.d), %{claim(w, other) | state: :archived})
      assert gone?.() == told, visibility
    end
  end
end
