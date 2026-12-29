defmodule Tejente.Knowledge.SystemPhaseAnswerTest do
  # XP5-XP10 (SPRINT-150, ADR-143): what a system answers with the code of its phase.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.NoticesWorld, only: [asks: 2, key: 1, start!: 1, system!: 3]
  import Tejente.Knowledge.Test.SystemPhaseWorld

  alias Tejente.Knowledge.ExternalSystems.Application.{Answer, Change, Disable, Enable, Resend}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Administrators, Clock, Env, Sender}
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Shared.Actor

  @at ~U[2026-12-10 10:00:00.000Z]
  @admin %Actor{id: "user-1", kind: :user}
  @day 86_400

  setup do
    w = world()
    Clock.set(w.env, @at)
    Administrators.add(w.env, "user-1", "marta", "marta@acme.example")
    Sender.answer(w.env, {:ok, 204})
    %{w: w}
  end

  defp later(w, seconds),
    do: Clock.set(w.env, DateTime.add(w.d.clock.now(w.d.scope), seconds, :second))

  defp at_system(w, build \\ %{}, extra \\ %{}) do
    delivery!(w, Map.merge(%{phases: phases(build)}, extra))
    started = start!(w)
    id = to_system!(w, started)
    %{started: started, id: id, code: code!(w)}
  end

  defp note(w, code, cmd), do: Answer.run(w.d, :note, code, cmd)
  defp done(w, code, cmd \\ %{reason: "Built."}), do: Answer.run(w.d, :close, code, cmd)
  defp block(w, code, cmd \\ %{reason: "No stock."}), do: Answer.run(w.d, :block, code, cmd)

  defp notes(w, id), do: w.d.work_notes.page(w.d.scope, id, nil, 100)

  defp refused(result) do
    assert {:error, %{code: code, message: message}} = result
    {code, message}
  end

  describe "a whole case" do
    test "XP5 XP6 goes from start to end with only the answers of the system", %{w: w} do
      %{id: id, code: code, started: s} = at_system(w)

      assert note(w, code, %{text: "Started the build."}) ==
               {:ok, %{work: :in_progress, case: :open}}

      assert done(w, code, %{reason: "Built.", note: "All green."}) ==
               {:ok, %{work: :done, case: :open}}

      assert ["All green.", "Started the build."] = Enum.map(notes(w, id), & &1.text)
      assert Enum.all?(notes(w, id), &(&1.author == "extsys_a" and &1.agent == nil))

      work = work!(w, id)
      assert work.result.reason == "Built."
      assert %{by: "extsys_a", kind: :state} = List.last(work.history)

      found = case!(w, s.case_id)
      assert found.phase == "review"
      assert [_, %{closed_by: "extsys_a"}, %{assignees: ["pedro"], work_id: next}] = found.steps

      # the next phase has its handoff, sent by the network
      handoffs = Env.db(w.d.scope).handoffs |> Tejente.Knowledge.Test.InMemory.OMap.values()
      assert [handoff] = Enum.filter(handoffs, &(&1.anchor.id == next))
      assert handoff.to == "pedro"
      assert handoff.sender == "system"
      {:ok, shown} = Works.Get.run(w.d, "pedro", %{id: next})
      assert shown.assignees == ["pedro"]
    end

    test "XP6 closing the last phase finishes the case and repeating it answers the same", %{w: w} do
      phases = [phase("build", %{system: "extsys_a"})]
      delivery!(w, %{phases: phases})
      %{work_id: id, case_id: case_id} = start!(w)
      code = code!(w)

      assert done(w, code) == {:ok, %{work: :done, case: :done}}
      assert done(w, code, %{reason: "Another."}) == {:ok, %{work: :done, case: :done}}
      assert work!(w, id).result.reason == "Built."
      assert case!(w, case_id).state == :done
    end
  end

  describe "a note" do
    test "XP5 with the same id adds one, and another text under it is refused", %{w: w} do
      %{id: id, code: code} = at_system(w)

      for _ <- 1..2,
          do: assert({:ok, _} = note(w, code, %{id: "run-7", text: "Half way."}))

      assert length(notes(w, id)) == 1

      assert {:note_id_used, _} = refused(note(w, code, %{id: "run-7", text: "Done."}))
      assert {:ok, _} = note(w, code, %{id: "run-8", text: "Done."})
      assert length(notes(w, id)) == 2
    end

    test "XP5 needs a text of 2,000 characters at most and keeps no forbidden data", %{w: w} do
      %{code: code} = at_system(w)
      assert {:invalid_input, _} = refused(note(w, code, %{}))
      assert {:invalid_input, _} = refused(note(w, code, %{text: String.duplicate("a", 2001)}))
      assert {:invalid_input, _} = refused(note(w, code, %{text: "a", id: 7}))
    end

    test "XP5 the note, the reason and the note of a close keep no forbidden data" do
      areas =
        Enum.map(Fixture.areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | forbidden_data: ["email"]}}
          a -> a
        end)

      w = world(areas: areas)
      Clock.set(w.env, @at)
      Sender.answer(w.env, {:ok, 204})
      %{id: id, code: code} = at_system(w)
      mail = "Write to ana@acme.example"

      for {action, cmd} <- [
            note: %{text: mail},
            close: %{reason: mail},
            close: %{reason: "ok", note: mail},
            block: %{reason: mail}
          ] do
        assert {:forbidden_data, _} = refused(Answer.run(w.d, action, code, cmd))
      end

      assert notes(w, id) == []
      assert work!(w, id).state == :in_progress
    end

    test "XP5 a work keeps 20 notes of a system at most", %{w: w} do
      %{code: code} = at_system(w)
      for n <- 1..20, do: assert({:ok, _} = note(w, code, %{text: "Step #{n}"}))
      assert {:notes_limit, _} = refused(note(w, code, %{text: "One more"}))
    end
  end

  describe "close" do
    test "XP6 needs a reason", %{w: w} do
      %{code: code} = at_system(w)
      assert {:reason_required, _} = refused(done(w, code, %{}))
    end

    test "XP6 where the phase asks, without branch is refused and with it takes its way", %{w: w} do
      build = %{branches: [%{answer: "yes"}, %{answer: "no", to: "rework"}], next: nil}

      phases = [
        phase("plan", %{person: "pedro"}, %{next: "build"}),
        phase("build", %{system: "extsys_a"}, build),
        phase("rework", %{person: "pedro"})
      ]

      delivery!(w, %{phases: phases})
      started = start!(w)
      id = to_system!(w, started)
      code = code!(w)

      assert {:branch_required, message} = refused(done(w, code))
      assert message =~ "yes or no"
      assert {:invalid_input, _} = refused(done(w, code, %{reason: "r", branch: "maybe"}))
      assert work!(w, id).state == :in_progress

      assert done(w, code, %{reason: "r", branch: "no"}) == {:ok, %{work: :done, case: :open}}
      assert case!(w, started.case_id).phase == "rework"
    end

    test "XP8 where the phase needs approval neither close nor the blocked exit is for it", %{
      w: w
    } do
      %{id: id, code: code} =
        at_system(w, %{requires_approval: true, blocked_exit: "plan", next: "review"})

      assert {:approval_required, _} = refused(done(w, code))
      assert {:approval_required, _} = refused(block(w, code))
      assert work!(w, id).state == :in_progress
      assert {:ok, _} = note(w, code, %{text: "Ready for approval."})
    end
  end

  describe "block" do
    test "XP7 by the blocked exit goes back and tells the system again if the phase is its own",
         %{w: w} do
      phases = [
        phase("build", %{system: "extsys_a"}, %{next: "test"}),
        phase("test", %{system: "extsys_b"}, %{blocked_exit: "build"})
      ]

      delivery!(w, %{phases: phases})
      %{case_id: case_id} = start!(w)
      {:ok, _} = done(w, code!(w))
      code = code!(w)

      assert block(w, code) == {:ok, %{work: :obsolete, case: :open}}
      assert block(w, code) == {:ok, %{work: :obsolete, case: :open}}
      found = case!(w, case_id)
      assert found.phase == "build"
      assert length(found.steps) == 3
      assert code!(w) != code
    end

    test "XP7 with a blocked handoff the work stays blocked and whoever it names is told", %{w: w} do
      %{id: id, code: code, started: s} =
        at_system(w, %{blocked_handoff: %{person: "marta"}})

      assert block(w, code) == {:ok, %{work: :blocked, case: :open}}
      assert case!(w, s.case_id).waits_for == %{people: ["marta"]}

      handoffs = Env.db(w.d.scope).handoffs |> Tejente.Knowledge.Test.InMemory.OMap.values()
      assert [%{to: "marta", sender: "system"}] = Enum.filter(handoffs, &(&1.anchor.id == id))

      assert {:ok, _} = note(w, code, %{text: "Stock came."})
      assert done(w, code) == {:ok, %{work: :done, case: :open}}
    end

    test "XP7 needs a reason", %{w: w} do
      %{code: code} = at_system(w)
      assert {:reason_required, _} = refused(block(w, code, %{}))
    end
  end

  describe "the authority of a code" do
    test "XP9 a wrong, foreign or malformed code is refused alike", %{w: w} do
      %{code: code, id: id} = at_system(w)
      [network, delivery, mac] = String.split(code, ".")
      other = Base.url_encode64("acme2", padding: false)

      wrong = [
        nil,
        "",
        "x",
        code <> "x",
        String.duplicate("a", 5_000),
        Enum.join([other, delivery, mac], "."),
        Enum.join([network, "msg_999", mac], "."),
        Enum.join([network, delivery <> <<0>>, mac], "."),
        Enum.join([network, delivery, Base.url_encode64("nope", padding: false)], "."),
        Enum.join([network, delivery, String.reverse(mac)], ".")
      ]

      answers =
        for bad <- wrong, action <- [:note, :close, :block] do
          refused(Answer.run(w.d, action, bad, %{text: "t", reason: "r"}))
        end

      assert [{:invalid_code, _}] = Enum.uniq(answers)
      assert work!(w, id).state == :in_progress
    end

    test "XP9 lasts 7 days from the first delivery", %{w: w} do
      %{code: code} = at_system(w)
      later(w, 7 * @day - 1)
      assert {:ok, _} = note(w, code, %{text: "Still here."})
      later(w, 1)
      assert {:invalid_code, _} = refused(note(w, code, %{text: "Late."}))
      assert {:invalid_code, _} = refused(done(w, code))
    end

    test "XP9 is of its work and its visit only", %{w: w} do
      %{code: first, id: id} = at_system(w)
      started = start!(w)
      second_id = to_system!(w, started)
      second = code!(w)

      assert {:ok, _} = done(w, first)
      assert work!(w, id).state == :done
      assert work!(w, second_id).state == :in_progress
      assert {:ok, _} = note(w, second, %{text: "Mine."})
      assert Enum.map(notes(w, second_id), & &1.text) == ["Mine."]
    end

    test "XP9 ends with a resend, a disabled system, or an area taken away", %{w: w} do
      %{code: code} = at_system(w)
      [%{id: delivery} | _] = w.d.deliveries.recent(w.d.scope, "extsys_a", 1)
      {:ok, _} = Resend.run(w.d, @admin, %{id: "extsys_a", delivery: delivery})
      assert {:invalid_code, _} = refused(done(w, code))
      second = code!(w)
      assert {:ok, _} = note(w, second, %{text: "New one."})

      {:ok, _} = Disable.run(w.d, @admin, %{id: "extsys_a"})
      assert {:invalid_code, _} = refused(done(w, second))
      {:ok, _} = Enable.run(w.d, @admin, %{id: "extsys_a"})
      assert {:invalid_code, _} = refused(done(w, second))
    end

    test "XP9 ends when the system loses the area", %{w: w} do
      %{code: code} = at_system(w)

      {:ok, _} =
        Change.run(w.d, @admin, %{id: "extsys_a", areas: ["regulations"], mail?: true, ip: "::1"})

      assert {:invalid_code, _} = refused(done(w, code))
    end

    test "XP10 a work somebody else ended, or took from the system, answers it has ended", %{w: w} do
      %{code: code, id: id} = at_system(w)
      {:ok, _} = close(w, "marta", id)

      for action <- [:note, :close, :block] do
        assert {:work_ended, _} =
                 refused(Answer.run(w.d, action, code, %{text: "t", reason: "r"}))
      end

      %{code: code, id: id} = at_system_again(w)
      cmd = %{request_id: Fixture.req(), id: id, assign: ["pedro"]}
      {:ok, _} = Works.Update.run(w.d, "marta", cmd, key("marta"))
      assert {:work_ended, _} = refused(done(w, code))
      assert work!(w, id).state == :in_progress
    end

    defp at_system_again(w) do
      id = to_system!(w, start!(w))
      %{id: id, code: code!(w)}
    end

    test "XP9 works while the delivery still waits for the answer of the system", %{w: w} do
      delivery!(w)
      to_system!(w, start!(w))
      Sender.answer(w.env, {:ok, 500})
      code = code!(w)

      assert done(w, code) == {:ok, %{work: :done, case: :open}}
    end

    test "XP8 reaches no other work: it is no actor and holds no permission", %{w: w} do
      at_system(w)

      assert {:error, %{code: :unknown_actor}} =
               Works.Get.run(w.d, "extsys_a", %{id: "work_1"})
    end

    test "XP13 the code is nowhere after the answers", %{w: w} do
      %{code: code, id: id, started: s} =
        at_system(w, %{}, %{notifies: [asks("extsys_b", ["work.closed"])]})

      {:ok, _} = note(w, code, %{id: "1", text: "n"})
      {:ok, _} = done(w, code)
      [_, _, mac] = String.split(code, ".")

      kept =
        inspect({Env.db(w.d.scope), work!(w, id), case!(w, s.case_id)},
          limit: :infinity,
          printable_limit: :infinity
        )

      refute kept =~ mac
      other = for %{url: url, body: body} <- Sender.sent(w.env), url =~ "extsys_b", do: body
      assert other != []
      refute Enum.any?(other, &(&1 =~ mac))
    end

    test "XP9 nothing for a system the network does not have any more", %{w: w} do
      %{code: code} = at_system(w)
      system!(w, "extsys_a", pending: true)
      assert {:invalid_code, _} = refused(done(w, code))
    end
  end
end
