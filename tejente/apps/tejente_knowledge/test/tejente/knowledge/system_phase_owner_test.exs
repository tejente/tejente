defmodule Tejente.Knowledge.SystemPhaseOwnerTest do
  # XP11, XP12 (SPRINT-150, ADR-143): who is told when a system does not answer, and asking it again.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.NoticesWorld, only: [start!: 1]
  import Tejente.Knowledge.Test.SystemPhaseWorld

  alias Tejente.Knowledge.ExternalSystems.Application.{
    Answer,
    Deliver,
    Disable,
    Reissue,
    Resend
  }

  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Administrators, Clock, Env, NetworkStatus, OMap, Sender}
  alias Tejente.Shared.Actor

  @at ~U[2026-12-10 10:00:00.000Z]
  @admin %Actor{id: "user-1", kind: :user}
  @hour 3600
  @day 86_400

  setup do
    w = world()
    Clock.set(w.env, @at)
    Administrators.add(w.env, "user-1", "marta", "marta@acme.example")
    Sender.answer(w.env, {:ok, 204})
    delivery!(w)
    started = start!(w)
    %{w: w, id: to_system!(w, started), case_id: started.case_id}
  end

  defp run(w), do: {:ok, _} = Deliver.run(w.d)

  defp later(w, seconds),
    do: Clock.set(w.env, DateTime.add(w.d.clock.now(w.d.scope), seconds, :second))

  # the handoffs the network sent about the work
  defp told(w, id) do
    Env.db(w.d.scope).handoffs
    |> OMap.values()
    |> Enum.filter(&(&1.anchor.id == id and &1.sender == "system"))
  end

  defp resend_case(w, who, case_id, request \\ nil),
    do: Reissue.run(w.d, who, %{request_id: request || Fixture.req(), id: case_id})

  describe "the owner of the area is told" do
    test "XP11 once when the notice was not delivered in 48 hours", %{w: w, id: id} do
      Sender.answer(w.env, {:ok, 500})
      run(w)
      later(w, 47 * @hour)
      run(w)
      assert told(w, id) == []

      later(w, 2 * @hour)
      run(w)
      assert [%{to: "role:partner"} = handoff] = told(w, id)
      text = hd(handoff.messages).text
      assert text =~ "Builder"
      assert text =~ "build"

      later(w, 10 * @day)
      run(w)
      assert length(told(w, id)) == 1
    end

    test "XP11 once when the code ends with the work open, not before", %{w: w, id: id} do
      run(w)
      later(w, 7 * @day - 60)
      run(w)
      assert told(w, id) == []

      later(w, 60)
      run(w)
      run(w)
      assert [%{to: "role:partner"}] = told(w, id)
    end

    test "XP11 when the system is disabled with its phase waiting", %{w: w, id: id} do
      run(w)
      {:ok, _} = Disable.run(w.d, @admin, %{id: "extsys_a"})
      run(w)
      assert [%{to: "role:partner"}] = told(w, id)
    end

    test "XP11 not of a work that was closed, by the system or a person", %{w: w, id: id} do
      {:ok, _} = close(w, "marta", id)
      run(w)
      later(w, 30 * @day)
      run(w)
      assert told(w, id) == []
    end

    test "XP11 not of a phase the system said is blocked", %{w: w, id: id} do
      code = code!(w)
      {:ok, _} = Answer.run(w.d, :block, code, %{reason: "No supplier."})
      before = length(told(w, id))
      later(w, 30 * @day)
      run(w)
      assert length(told(w, id)) == before
    end
  end

  describe "a handoff that cannot be sent" do
    test "XP11 waits its turn again, and is sent later", %{w: w, id: id} do
      run(w)
      later(w, 8 * @day)
      NetworkStatus.record(w.d.scope, :suspended)
      run(w)
      assert told(w, id) == []
      assert w.d.deliveries.unanswered(w.d.scope, w.d.clock.now(w.d.scope)) == []

      NetworkStatus.record(w.d.scope, :active)
      later(w, @hour)
      run(w)
      assert [_] = told(w, id)
    end
  end

  describe "asking the system again (case-resend)" do
    test "XP12 sends a new code and ends the one before", %{w: w, id: id, case_id: case_id} do
      old = code!(w)

      assert {:ok, %{case_id: ^case_id, work_id: ^id, phase: "build"}} =
               resend_case(w, "marta", case_id)

      new = code!(w)
      assert new != old

      assert {:error, %{code: :invalid_code}} = Answer.run(w.d, :note, old, %{text: "a"})
      assert {:ok, _} = Answer.run(w.d, :note, new, %{text: "a"})
    end

    test "XP12 a repeat of the request sends nothing more", %{w: w, case_id: case_id} do
      run(w)
      {:ok, first} = resend_case(w, "marta", case_id, "again-1")
      code = code!(w)
      assert {:ok, ^first} = resend_case(w, "marta", case_id, "again-1")
      assert code!(w) == code
      assert {:ok, _} = Answer.run(w.d, :note, code, %{text: "a"})
    end

    test "XP12 works after the code ended and the log forgot the notice", %{
      w: w,
      case_id: case_id
    } do
      run(w)
      later(w, 40 * @day)
      # one run tells the owner, the next forgets the notice
      run(w)
      run(w)
      assert w.d.deliveries.recent(w.d.scope, "extsys_a", 10) == []

      assert {:ok, _} = resend_case(w, "marta", case_id)
      code = code!(w)
      assert {:ok, %{work: :in_progress}} = Answer.run(w.d, :note, code, %{text: "a"})
    end

    test "XP12 a code asked again on day 27 lasts its 7 days", %{w: w, id: id, case_id: case_id} do
      run(w)
      later(w, 27 * @day)
      run(w)
      {:ok, _} = resend_case(w, "marta", case_id)
      code = code!(w)

      later(w, 4 * @day)
      run(w)
      assert {:ok, _} = Answer.run(w.d, :note, code, %{text: "a"})
      before = length(told(w, id))

      later(w, 4 * @day)
      run(w)
      assert length(told(w, id)) == before + 1
    end

    test "XP12 asked again on day 29 with the system down, the owner is told", %{
      w: w,
      id: id,
      case_id: case_id
    } do
      run(w)
      later(w, 29 * @day)
      run(w)
      before = length(told(w, id))
      Sender.answer(w.env, {:ok, 500})
      {:ok, _} = resend_case(w, "marta", case_id)

      later(w, 2 * @day + @hour)
      run(w)
      assert length(told(w, id)) == before + 1
    end

    test "XP12 is only of who decides in the area, and of a case its system holds", %{
      w: w,
      id: id,
      case_id: case_id
    } do
      run(w)
      assert {:error, %{code: :forbidden}} = resend_case(w, "pedro", case_id)

      {:ok, _} = close(w, "marta", id)
      assert {:error, %{code: :invalid_transition}} = resend_case(w, "marta", case_id)
    end

    test "XP12 is refused when the system may not be told", %{w: w, case_id: case_id} do
      run(w)
      {:ok, _} = Disable.run(w.d, @admin, %{id: "extsys_a"})
      assert {:error, %{code: :invalid_transition}} = resend_case(w, "marta", case_id)
    end

    test "XP12 Send again of the page gives a new code too", %{w: w} do
      old = code!(w)
      [%{id: delivery} | _] = w.d.deliveries.recent(w.d.scope, "extsys_a", 1)
      {:ok, _} = Resend.run(w.d, @admin, %{id: "extsys_a", delivery: delivery})
      new = code!(w)
      assert new != old
      assert {:error, %{code: :invalid_code}} = Answer.run(w.d, :note, old, %{text: "a"})
    end
  end
end
