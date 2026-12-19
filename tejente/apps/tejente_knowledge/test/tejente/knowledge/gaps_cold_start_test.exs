defmodule Tejente.Knowledge.GapsColdStartTest do
  @moduledoc "GP1–GP6 (request 16): gaps as the cold-start instrument."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Gaps.Application.{ExpectQuestions, ReportGap}
  alias Tejente.Knowledge.Search.Application.{Explore, Search}
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @q "Which carpentry supplier do we use in Benimaclet?"
  @other "How many weeks does the roof waterproofing cure?"

  defp world(opts \\ []), do: Tejente.Knowledge.Test.Fixture.setup(opts)

  defp ask(w, actor, question, extra \\ %{}) do
    {:ok, r} = Search.run(w.d, actor, Map.merge(%{question: question}, extra))
    r
  end

  defp gaps(w), do: w.d.scope |> Env.db() |> Map.fetch!(:gaps) |> OMap.values()

  defp queue(w, actor, p \\ %{}) do
    {:ok, r} = Explore.run(w.d, actor, Map.put(p, :mode, :to_review))
    r.review
  end

  describe "GP1 an unanswered search registers its gap" do
    test "a search nobody can answer leaves a predicted gap with who asked, without report_gap" do
      w = world()
      ask(w, "pedro", @q, %{areas: ["projects"]})

      assert [gap] = gaps(w)
      assert %{kind: :predicted, state: :predicted, area: "projects", origin: :searched} = gap
      assert gap.question == @q
      assert gap.requesters == ["pedro"] and gap.count == 1
      assert gap.roles == ["role:employee"]
    end

    test "the same question again from the same person adds nobody" do
      w = world()
      for _ <- 1..3, do: ask(w, "pedro", @q)
      assert [%{count: 1, requesters: ["pedro"]}] = gaps(w)
    end

    test "a lookup that is not a question, a switched-off network and a weak answer register nothing" do
      w = world()
      {:ok, _} = Search.run(w.d, "pedro", %{question: @q}, %{record: false})
      assert gaps(w) == []

      off = world(config: %{auto_gaps: false})
      ask(off, "pedro", @q)
      assert gaps(off) == []

      weak = world(config: [answer_threshold: 0.9, weak_threshold: 0.05, gap_similarity: 0.5])

      active_claim(weak,
        area: "building-solutions",
        text: "Ventilated facade insulation uses 8 cm mineral wool in zone B."
      )

      assert ask(weak, "pedro", @q).outcome == :weak
      assert gaps(weak) == []
    end

    test "a question the network answers registers nothing" do
      w = world()
      active_claim(w, area: "projects", text: @q)
      assert ask(w, "pedro", @q).outcome == :answered
      assert gaps(w) == []
    end
  end

  describe "GP2 and GP3 who asks, and in what order the owner sees it" do
    test "another person raises the count, and a new role raises the roles" do
      w = world()
      ask(w, "pedro", @q, %{areas: ["projects"]})
      ask(w, "marta", @q, %{areas: ["projects"]})
      ask(w, "ana", @q, %{areas: ["projects"]})

      assert [gap] = gaps(w)
      assert gap.count == 3
      assert Enum.sort(gap.roles) == ["role:employee", "role:partner", "role:site-manager"]
    end

    test "the owner sees first what more roles asked for, then what more people asked" do
      w = world()

      # one role asked for the first, two roles for the second, the same two roles plus a third person for the third
      ask(w, "pedro", @q, %{areas: ["projects"]})
      ask(w, "pedro", @other, %{areas: ["projects"]})
      ask(w, "ana", @other, %{areas: ["projects"]})

      %{predicted: [first, second]} = queue(w, "marta")
      assert first.question == @other and first.roles == 2 and first.count == 2
      assert second.question == @q and second.roles == 1
      assert first.origin == :searched
    end

    test "the order survives paging: one gap per page, none repeated or lost" do
      w = world()

      for {q, who} <- [
            {@q, ["pedro"]},
            {@other, ["pedro", "ana"]},
            {"Who signs the final certificate?", ["pedro", "ana", "luis"]}
          ],
          a <- who,
          do: ask(w, a, q, %{areas: ["projects"]})

      first = queue(w, "marta", %{list: :predicted, limit: 1})
      assert [%{question: "Who signs the final certificate?"}] = first.predicted

      second =
        queue(w, "marta", %{list: :predicted, limit: 1, cursor: first.next_cursor.predicted})

      assert [%{question: @other}] = second.predicted

      third =
        queue(w, "marta", %{list: :predicted, limit: 1, cursor: second.next_cursor.predicted})

      assert [%{question: @q}] = third.predicted
      refute third[:next_cursor]
    end

    test "report_gap by someone else joins the automatic gap and promotes it" do
      w = world()
      ask(w, "pedro", @q, %{areas: ["projects"]})

      assert {:ok, %{is_new: false, promoted: true, count: 2}} =
               ReportGap.run(w.d, "ana", %{request_id: req(), question: @q})

      assert [%{state: :open, roles: roles}] = gaps(w)
      assert length(roles) == 2
    end
  end

  describe "GP4 expect_questions" do
    defp expect(w, actor, area, questions) do
      ExpectQuestions.run(w.d, actor, %{request_id: req(), area: area, questions: questions})
    end

    test "the owner declares questions: the unanswered ones are born as gaps with nobody behind them" do
      w = world()
      active_claim(w, area: "projects", text: @other)

      Tejente.Knowledge.Test.InMemory.ScriptedJudge.respond(w.env, fn question, _claim ->
        Tejente.Knowledge.Test.InMemory.ScriptedJudge.verdict(question == @other, 0.9)
      end)

      ask(w, "pedro", "Who signs the final certificate?", %{areas: ["projects"]})

      assert {:ok, r} =
               expect(w, "marta", "projects", [@q, @other, "Who signs the final certificate?", @q])

      assert [%{question: @q}] = r.created
      reasons = Map.new(r.skipped, &{&1.reason, &1})
      assert %{answered: %{claim_id: _}, already_a_gap: %{gap_id: _}, repeated: _} = reasons

      declared = Enum.find(gaps(w), &(&1.id == hd(r.created).gap_id))

      assert %{origin: :declared, area: "projects", state: :predicted, requesters: [], count: 0} =
               declared

      # and the owner sees it, marked
      assert %{predicted: predicted} = queue(w, "marta")
      assert Enum.any?(predicted, &(&1.question == @q and &1.origin == :declared))
    end

    test "a declared gap does not count as an asker: the first person to ask becomes the first requester" do
      w = world()
      {:ok, _} = expect(w, "marta", "projects", [@q])
      ask(w, "pedro", @q, %{areas: ["projects"]})
      assert [%{origin: :declared, requesters: ["pedro"], count: 1}] = gaps(w)
    end

    test "only an owner of the area, and for an area they see" do
      w = world()
      assert {:error, %{code: :forbidden}} = expect(w, "pedro", "projects", [@q])
      assert {:error, %{code: :area_not_found}} = expect(w, "marta", "nowhere", [@q])
      assert {:error, %{code: :invalid_input}} = expect(w, "marta", "projects", [])

      assert {:error, %{code: :invalid_input}} =
               expect(w, "marta", "projects", for(i <- 1..21, do: "q#{i}?"))
    end

    test "an area holds at most 100 declared questions open" do
      w = world()

      for n <- 0..4 do
        qs = for i <- 1..20, do: "Declared question number #{n * 20 + i} about zone #{n}#{i}?"
        assert {:ok, %{created: created}} = expect(w, "marta", "projects", qs)
        assert created != []
      end

      declared = Enum.count(gaps(w), &(&1.origin == :declared))
      assert declared <= ExpectQuestions.per_area()

      if declared >= ExpectQuestions.per_area() do
        assert {:error, %{code: :limit_reached, message: message}} =
                 expect(w, "marta", "projects", ["One more?"])

        assert message =~ "at most 100"
      end
    end

    test "the same request answers the same" do
      w = world()
      cmd = %{request_id: req(), area: "projects", questions: [@q]}
      {:ok, first} = ExpectQuestions.run(w.d, "marta", cmd)
      {:ok, again} = ExpectQuestions.run(w.d, "marta", cmd)
      assert first == again
      assert [_one] = gaps(w)
    end
  end

  describe "GP5 closing with a notice" do
    test "a claim that answers the question notifies everyone who asked, automatic askers included" do
      w = world()
      ask(w, "pedro", @q, %{areas: ["building-solutions"]})
      ask(w, "marta", @q, %{areas: ["building-solutions"]})
      [gap] = gaps(w)
      assert gap.requesters == ["pedro", "marta"]

      {:ok, r} =
        Propose.run(
          w.d,
          "pedro",
          cmd(area: "building-solutions", text: "We use Aluminios Levante.", resolves_gap: gap.id)
        )

      {:ok, _} = Decide.run(w.d, "ana", %{request_id: req(), ids: [r.claim_id], action: :approve})

      for who <- ["pedro", "marta"] do
        assert [%{notice: %{items: [%{summary: summary}]}}] = delivered(w, who)
        assert summary =~ "now has an answer"
      end
    end
  end
end
