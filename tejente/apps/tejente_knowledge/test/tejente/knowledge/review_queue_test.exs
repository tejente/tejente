defmodule Tejente.Knowledge.ReviewQueueTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Search.Application.Explore
  alias Tejente.Knowledge.Test.InMemory.OMap

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @epdm "Roof waterproofing uses EPDM."

  defp queue(w, actor, p \\ %{}) do
    {:ok, r} = Explore.run(w.d, actor, Map.put(p, :mode, :to_review))
    r.review
  end

  defp dispute(w, cmd) do
    {:ok, r} = Dispute.run(w.d, "pedro", Map.put(cmd, :request_id, req()))
    r
  end

  defp busy do
    w = setup()
    wool = active_claim(w, area: "building-solutions", text: @wool)
    epdm = active_claim(w, area: "building-solutions", text: @epdm)
    membrane = active_claim(w, area: "building-solutions", text: "Roofs use an EPDM membrane.")

    {:ok, %{claim_id: change}} =
      Propose.run(
        w.d,
        "pedro",
        cmd(
          area: "building-solutions",
          type: :change,
          about: wool,
          text: "Ventilated facade insulation uses 10 cm mineral wool in zone B."
        )
      )

    doubtful = dispute(w, %{id: wool, type: :doubtful, reason: "6 cm on site."})
    duplicate = dispute(w, %{id: epdm, type: :duplicate, against: membrane, reason: "Same"})

    {:ok, %{gap_id: gap_id}} =
      ReportGap.run(w.d, "pedro", %{
        request_id: req(),
        question: "Which stone supplier?",
        suggested_area: "building-solutions"
      })

    %{w: w, wool: wool, change: change, doubtful: doubtful, duplicate: duplicate, gap_id: gap_id}
  end

  describe "review queue" do
    test "RQ1 lists the proposals, disputes and gaps of the areas the actor decides on" do
      %{
        w: w,
        wool: wool,
        change: change,
        doubtful: doubtful,
        duplicate: duplicate,
        gap_id: gap_id
      } =
        busy()

      q = queue(w, "ana")

      assert [
               %{
                 id: ^change,
                 about: ^wool,
                 current_text: @wool,
                 author: "pedro",
                 area: "building-solutions"
               }
             ] = q.proposals

      assert Enum.sort(Enum.map(q.disputes, & &1.id)) ==
               Enum.sort([doubtful.dispute_id, duplicate.dispute_id])

      assert %{text: @wool, reasons: ["6 cm on site."]} =
               Enum.find(q.disputes, &(&1.id == doubtful.dispute_id))

      assert q.gaps == [
               %{
                 id: gap_id,
                 kind: :real,
                 area: "building-solutions",
                 question: "Which stone supplier?",
                 count: 1,
                 roles: 1,
                 origin: :reported
               }
             ]

      assert q.predicted == []

      assert q.totals == %{
               proposals: 1,
               disputes: 2,
               gaps: 1,
               predicted: 0,
               skill_versions: 0,
               pointers: 0,
               pointer_revisions: 0
             }
    end

    test "RQ1 is empty for someone who decides nothing, whatever they can see" do
      %{w: w} = busy()

      for actor <- ["pedro", "luis", "agent:minutes"],
          do:
            assert(
              queue(w, actor).totals == %{
                proposals: 0,
                disputes: 0,
                gaps: 0,
                predicted: 0,
                skill_versions: 0,
                pointers: 0,
                pointer_revisions: 0
              }
            )
    end

    test "RQ1 lists the gaps the use predicted for the areas the actor decides on" do
      %{w: w, gap_id: gap_id} = busy()
      gap = OMap.get(db(w).gaps, gap_id)

      :ok =
        w.d.gaps.save(tx(w.d), %{
          gap
          | kind: :predicted,
            state: :predicted,
            requesters: [],
            count: 0
        })

      q = queue(w, "ana")
      assert [%{id: ^gap_id, kind: :predicted, area: "building-solutions"}] = q.predicted
      assert q.totals.predicted == 1

      # A prediction belongs to the areas its owner can close, not to anyone who sees it.
      assert queue(w, "pedro").predicted == []
    end

    test "RQ1 limits each list and keeps the totals, and filters by area" do
      %{w: w} = busy()
      q = queue(w, "ana", %{limit: 1})
      assert [length(q.disputes), q.totals.disputes] == [1, 2]
      assert queue(w, "ana", %{areas: ["projects"]}).totals.proposals == 0
    end

    test "RQ1 drops what has been decided" do
      %{w: w, change: change} = busy()

      {:ok, _} =
        Decide.run(w.d, "ana", %{request_id: req(), ids: [change], action: :reject, reason: "No"})

      assert queue(w, "ana").proposals == []
    end
  end

  describe "review queue pages" do
    defp many_proposals(w, n) do
      base = active_claim(w, area: "building-solutions", text: @wool)

      for i <- 1..n do
        {:ok, %{claim_id: id}} =
          Propose.run(
            w.d,
            "pedro",
            cmd(
              area: "building-solutions",
              type: :change,
              about: base,
              text: "Ventilated facade insulation uses #{i + 10} cm mineral wool in zone B."
            )
          )

        id
      end
    end

    defp walk(w, list, cursor \\ nil, acc \\ []) do
      p = %{list: list, limit: 20}
      p = if cursor, do: Map.put(p, :cursor, cursor), else: p
      q = queue(w, "ana", p)
      acc = acc ++ Map.fetch!(q, list)

      case q[:next_cursor] && q.next_cursor[list] do
        nil -> {acc, q}
        next -> walk(w, list, next, acc)
      end
    end

    test "RQ2 walks 25 pending proposals in pages with no repeats and no omissions" do
      w = setup()
      ids = many_proposals(w, 25)

      first = queue(w, "ana", %{limit: 20})
      assert length(first.proposals) == 20
      assert first.totals.proposals == 25

      {all, last} = walk(w, :proposals)
      read = Enum.map(all, & &1.id)
      assert length(read) == first.totals.proposals
      assert Enum.sort(read) == Enum.sort(ids)
      assert read == Enum.uniq(read)
      assert [] == last.disputes ++ last.gaps ++ last.predicted
      refute last[:next_cursor]
    end

    test "RQ2 the first page offers a cursor only when more remain" do
      w = setup()
      many_proposals(w, 3)
      refute queue(w, "ana", %{limit: 5})[:next_cursor]
      assert %{proposals: cursor} = queue(w, "ana", %{limit: 2}).next_cursor
      assert is_binary(cursor)
    end

    test "RQ2 pages disputes and open gaps the same way" do
      %{w: w} = busy()
      q = queue(w, "ana", %{list: :disputes, limit: 1})
      assert [%{}] = q.disputes
      assert q.proposals == []
      assert q.totals.disputes == 2
      assert {[_, _], _} = walk_limit(w, :disputes, 1)
    end

    defp walk_limit(w, list, limit, cursor \\ nil, acc \\ []) do
      p = %{list: list, limit: limit}
      p = if cursor, do: Map.put(p, :cursor, cursor), else: p
      q = queue(w, "ana", p)
      acc = acc ++ Map.fetch!(q, list)

      case q[:next_cursor] && q.next_cursor[list] do
        nil -> {acc, q}
        next -> walk_limit(w, list, limit, next, acc)
      end
    end

    test "PG1 PG2 to_review pages take up to 100, 5 by default, and add up to the total" do
      w = setup()
      ids = many_proposals(w, 101)

      assert length(queue(w, "ana").proposals) == 5

      first = queue(w, "ana", %{limit: 100})
      assert length(first.proposals) == 100
      assert first.totals.proposals == 101
      cursor = first.next_cursor.proposals
      rest = queue(w, "ana", %{list: :proposals, limit: 100, cursor: cursor})
      refute rest[:next_cursor]
      assert Enum.sort(Enum.map(first.proposals ++ rest.proposals, & &1.id)) == Enum.sort(ids)

      for bad <- [0, 101] do
        assert {:error, %{code: :invalid_input, message: "limit must be between 1 and 100"}} =
                 Explore.run(w.d, "ana", %{mode: :to_review, limit: bad})
      end

      assert {:error, %{code: :invalid_input, message: "limit must be between 1 and 20"}} =
               Explore.run(w.d, "ana", %{mode: :popular, limit: 21})
    end

    test "RQ3 deciding between pages does not break the next one" do
      w = setup()
      many_proposals(w, 25)
      first = queue(w, "ana", %{limit: 20})
      cursor = first.next_cursor.proposals

      for p <- first.proposals do
        {:ok, _} =
          Decide.run(w.d, "ana", %{request_id: req(), ids: [p.id], action: :reject, reason: "No"})
      end

      rest = queue(w, "ana", %{limit: 20, cursor: cursor})
      assert length(rest.proposals) == 5
      assert rest.totals.proposals == 5
    end

    test "RQ4 cursor or list outside to_review, an unknown list and a bad cursor are refused" do
      w = setup()

      assert {:error, %{code: :invalid_input}} =
               Explore.run(w.d, "ana", %{mode: :popular, cursor: "x"})

      assert {:error, %{code: :invalid_input}} =
               Explore.run(w.d, "ana", %{mode: :to_review, list: :nope})

      assert {:error, %{code: :invalid_cursor}} =
               Explore.run(w.d, "ana", %{mode: :to_review, cursor: "garbage"})
    end
  end
end
