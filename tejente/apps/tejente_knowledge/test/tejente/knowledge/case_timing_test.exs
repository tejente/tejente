defmodule Tejente.Knowledge.CaseTimingTest do
  @moduledoc "WF26–WF31 (ADR-082): expected time, the late sweep and the routes of a blocked phase."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.{Get, Search, Start, SweepLate}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Handoffs.Application.Acknowledge
  alias Tejente.Knowledge.Pending.Application.Pending
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.Propose

  @extra [
    %{id: "lead", kind: :person, roles: ["role:lead", "role:employee"]},
    %{id: "lead2", kind: :person, roles: ["role:lead", "role:employee"]}
  ]

  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    Fixture.setup(areas: Fixture.areas() ++ [secret], actors: Fixture.actors() ++ @extra)
  end

  defp phase(name, fields) do
    Map.merge(
      %{name: name, responsible: %{person: "pedro"}, closes: "c", work_title: "#{name} {case}"},
      fields
    )
  end

  defp workflow!(w, phases, area \\ "projects", by \\ "pedro") do
    {:ok, created} =
      Propose.run(w.d, by, %{request_id: req(), area: area, name: "Flow", phases: phases})

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [created.version_id], action: :approve})

    created
  end

  defp start!(w, who \\ "marta") do
    {:ok, started} = Start.run(w.d, who, %{request_id: req(), area: "projects", name: "Acme"})
    started
  end

  defp key(id), do: %{key: id, key_id: id, available: [id]}

  defp update(w, who, id, fields, opts \\ %{}),
    do:
      Works.Update.run(
        w.d,
        who,
        Map.merge(%{request_id: req(), id: id}, fields),
        Map.merge(key(who), opts)
      )

  # takes the work by acknowledging its handoff, which leaves nothing that blocks
  defp ack!(w, who, id) do
    [handoff | _] = handoffs(w, id)

    {:ok, _} =
      Acknowledge.run(w.d, who, %{request_id: req(), handoff_id: handoff.id}, key(who))
  end

  defp take!(w, who, id) do
    {:ok, result} = update(w, who, id, %{state: :in_progress})
    result
  end

  defp block!(w, who, id, opts \\ %{}) do
    {:ok, result} = update(w, who, id, %{state: :blocked, reason: "No data."}, opts)
    result
  end

  defp close!(w, who, id, extra \\ %{}) do
    cmd = Map.merge(%{request_id: req(), id: id, outcome: :done, reason: "Ready."}, extra)
    {:ok, result} = Works.Close.run(w.d, who, cmd, key(who))
    result
  end

  defp work(w, id), do: w.d.work.get(w.d.scope, id)
  defp works(w), do: w.d.work.list(w.d.scope, %{})

  defp case!(w, who, id) do
    {:ok, found} = Get.run(w.d, who, %{id: id})
    found
  end

  defp later(w, days), do: Clock.advance_days(w.env, days)
  defp sweep!(w), do: w.d |> SweepLate.run() |> then(fn {:ok, r} -> r end)

  defp notices(w, start) do
    w.d.scope
    |> w.d.outbox.pending(100)
    |> Enum.filter(&String.starts_with?(&1.summary, start))
  end

  defp handoffs(w, about),
    do: w.d.scope |> w.d.handoffs.list() |> Enum.filter(&(&1.anchor == %{type: :work, id: about}))

  defp pending_items(w, who) do
    {:ok, result} =
      Pending.run(w.d, who, %{types: [:work]}, %{
        key: who,
        key_id: who,
        available: [who],
        permissions: ["knowledge.work.read", "knowledge.handoff.read"]
      })

    result |> Map.get(:groups, []) |> Enum.flat_map(& &1.items)
  end

  defp timed(on_overdue \\ nil, responsible \\ %{person: "pedro"}) do
    [
      phase("Draft", %{
        responsible: responsible,
        expected_time: "P2D",
        on_overdue: on_overdue,
        next: "Send"
      }),
      phase("Send", %{responsible: %{person: "ana"}})
    ]
  end

  describe "expected time" do
    test "WF26 counts from the take, not from the creation of the work" do
      w = world()
      workflow!(w, timed())
      %{work_id: id, case_id: case_id} = start!(w)

      later(w, 30)
      assert sweep!(w).late == []
      refute Map.get(case!(w, "pedro", case_id), :delayed)

      take!(w, "pedro", id)
      later(w, 1)
      refute Map.get(case!(w, "pedro", case_id), :delayed)
      later(w, 1)
      assert case!(w, "pedro", case_id).delayed
    end

    test "WF26 acknowledging the assignment handoff starts it" do
      w = world()
      workflow!(w, timed())
      %{work_id: id} = start!(w)
      [handoff] = handoffs(w, id)

      {:ok, _} =
        Acknowledge.run(w.d, "pedro", %{request_id: req(), handoff_id: handoff.id}, key("pedro"))

      later(w, 3)
      assert sweep!(w).late == [id]
    end

    test "WF26 back to open stops it and the next take starts again" do
      w = world()
      workflow!(w, timed())
      %{work_id: id, case_id: case_id} = start!(w)
      take!(w, "pedro", id)
      later(w, 1)
      {:ok, _} = update(w, "pedro", id, %{state: :open})
      later(w, 5)
      assert sweep!(w).late == []

      take!(w, "pedro", id)
      later(w, 1)
      assert sweep!(w).late == []
      refute Map.get(case!(w, "pedro", case_id), :delayed)
    end
  end

  describe "the sweep" do
    test "WF27 WF28 marks a late phase once, urgent in pending and the case delayed" do
      w = world()
      workflow!(w, timed())
      %{work_id: id, case_id: case_id} = start!(w)
      ack!(w, "pedro", id)

      assert [%{urgency: urgency}] = pending_items(w, "pedro")
      assert urgency == :normal

      later(w, 3)
      assert [%{urgency: :expires, id: ^id}] = pending_items(w, "pedro")

      assert sweep!(w).late == [id]
      assert sweep!(w).late == []
      later(w, 3)
      assert sweep!(w).late == []

      assert [%{urgency: :expires, expires_at: %DateTime{}}] = pending_items(w, "pedro")
      assert case!(w, "marta", case_id).delayed
      assert {:ok, %{cases: [%{delayed: true}]}} = Search.run(w.d, "marta", %{})
      assert work(w, id).state == :in_progress

      events = w.d.events.read_after(w.d.scope, 0, 500)
      assert Enum.count(events, &(&1.event.type == "WorkOverdue")) == 1
    end

    test "WF28 the delay ends when the phase is left" do
      w = world()
      workflow!(w, timed())
      %{work_id: id, case_id: case_id} = start!(w)
      take!(w, "pedro", id)
      later(w, 3)
      sweep!(w)
      close!(w, "pedro", id)

      found = case!(w, "marta", case_id)
      refute Map.get(found, :delayed)
      assert [%{late: true} | _] = found.steps
    end

    test "WF27 reopen gives a role work back to its role, and a later take counts again" do
      w = world()
      workflow!(w, timed("reopen", %{role: "role:lead"}))
      %{work_id: id, case_id: case_id} = start!(w)
      ack!(w, "lead", id)
      later(w, 3)

      assert %{late: [^id], reopened: [^id]} = sweep!(w)
      reopened = work(w, id)
      assert reopened.state == :open
      assert reopened.assignees == []
      assert reopened.claim == nil
      assert case!(w, "marta", case_id).delayed
      assert [%{id: ^id, urgency: :expires}] = pending_items(w, "lead2")
      assert sweep!(w).late == []

      take!(w, "lead2", id)
      later(w, 3)
      assert sweep!(w).late == [id]
    end

    test "WF28 a holder taking over a lapsed lease keeps the case delayed" do
      w = world()
      workflow!(w, timed(nil, %{role: "role:lead"}))
      %{work_id: id, case_id: case_id} = start!(w)
      take!(w, "lead", id)
      later(w, 3)

      take!(w, "lead2", id)

      assert work(w, id).assignees |> Enum.map(& &1.id) == ["lead2"]
      assert case!(w, "marta", case_id).delayed
      assert sweep!(w).late == []
      later(w, 3)
      assert sweep!(w).late == [id]
    end

    test "WF28 back to open after the due time keeps the case delayed" do
      w = world()
      workflow!(w, timed())
      %{work_id: id, case_id: case_id} = start!(w)
      take!(w, "pedro", id)
      later(w, 3)
      {:ok, _} = update(w, "pedro", id, %{state: :open})

      assert case!(w, "marta", case_id).delayed
    end

    test "WF27 a blocked work is only told, never reopened" do
      w = world()
      workflow!(w, timed("reopen", %{role: "role:lead"}))
      %{work_id: id} = start!(w)
      take!(w, "lead", id)
      block!(w, "lead", id)
      later(w, 3)

      assert %{late: [^id], reopened: []} = sweep!(w)
      assert work(w, id).state == :blocked
    end
  end

  defp blocking(exit_fields, review \\ %{}) do
    [
      phase("Draft", %{next: "Review"}),
      phase("Review", Map.merge(Map.merge(%{next: "Send"}, review), exit_fields)),
      phase("Send", %{responsible: %{person: "ana"}})
    ]
  end

  defp at_review(w) do
    started = start!(w)
    %{case: %{next_work_id: review}} = close!(w, "pedro", started.work_id)
    take!(w, "pedro", review)
    {started.case_id, review}
  end

  describe "blocked exits" do
    test "WF29 a rescue phase gets a work and the blocked one is closed" do
      w = world()

      workflow!(
        w,
        blocking(%{blocked_exit: "Rescue"}) ++
          [phase("Rescue", %{responsible: %{person: "ana"}})]
      )

      {case_id, review} = at_review(w)
      result = block!(w, "pedro", review)

      assert %{phase: "Rescue", next_work_id: rescue_id} = result.case
      assert %{to: "ana", status: :sent} in result.handoffs
      assert work(w, review).state == :obsolete
      assert work(w, rescue_id).assignees |> Enum.map(& &1.id) == ["ana"]

      found = case!(w, "marta", case_id)
      assert found.phase == "Rescue"

      assert [_, %{phase: "Review", outcome: :blocked}, %{phase: "Rescue", visit: 1}] =
               found.steps

      assert Enum.any?(found.history, &(&1.kind == :blocked))
    end

    test "WF29 going back to an earlier phase is a new visit and repeating creates nothing" do
      w = world()
      workflow!(w, blocking(%{blocked_exit: "Draft"}))
      {case_id, review} = at_review(w)

      cmd = %{request_id: req(), id: review, state: :blocked, reason: "Redo."}
      {:ok, first} = Works.Update.run(w.d, "pedro", cmd, key("pedro"))
      count = length(works(w))
      {:ok, second} = Works.Update.run(w.d, "pedro", cmd, key("pedro"))

      assert first.case.next_work_id == second.case.next_work_id
      assert length(works(w)) == count
      again = first.case.next_work_id
      assert work(w, again).visit == 2
      assert first.handoffs == [%{to: "pedro", status: :self}]

      %{case: %{phase: "Review", next_work_id: review2}} = close!(w, "pedro", again)
      assert work(w, review2).visit == 2
      assert case!(w, "marta", case_id).phase == "Review"
    end

    test "WF29 nobody to do the target stalls the case and tells the owner" do
      w = world()

      workflow!(
        w,
        [
          phase("Review", %{responsible: %{person: "marta"}, blocked_exit: "Rescue"}),
          phase("Rescue", %{})
        ],
        "secret",
        "marta"
      )

      {:ok, started} = Start.run(w.d, "marta", %{request_id: req(), area: "secret", name: "S"})
      take!(w, "marta", started.work_id)
      result = block!(w, "marta", started.work_id)

      assert %{stalled: %{phase: "Rescue"}, next_work_id: nil} =
               Map.merge(%{next_work_id: nil}, result.case)

      assert work(w, started.work_id).state == :obsolete
      assert case!(w, "marta", started.case_id).stalled
    end

    test "WF29 an approval phase takes a phase exit only with a key that may decide" do
      w = world()
      workflow!(w, blocking(%{blocked_exit: "Draft"}, %{requires_approval: true}))
      {_case_id, review} = at_review(w)

      assert {:error, %{code: :approval_required}} =
               update(w, "pedro", review, %{state: :blocked, reason: "No."})

      assert work(w, review).state == :in_progress
      assert %{case: %{phase: "Draft"}} = block!(w, "pedro", review, %{decide: true})
    end

    test "WF29 a phase without a route stays blocked and the owner of the area is told" do
      w = world()
      workflow!(w, blocking(%{}))
      {case_id, review} = at_review(w)
      result = block!(w, "pedro", review)

      assert %{phase: "Review", next_work_id: nil} = Map.put_new(result.case, :next_work_id, nil)
      assert %{to: "role:partner", status: :sent} in result.handoffs
      assert work(w, review).state == :blocked

      assert [%{recipient: "role:partner"}] = notices(w, "Caso bloqueado")
      assert Enum.any?(handoffs(w, review), &(&1.to == "role:partner"))

      assert %{phase: "Review", blocked: true, waits_for: %{role: "role:partner"}} =
               case!(w, "marta", case_id)
    end

    # assigning and blocking in one call sends both handoffs, also to the same person (ADR-082)
    test "WF29 assigning and blocking in one update tells the next phase too" do
      w = world()

      workflow!(
        w,
        blocking(%{blocked_exit: "Rescue"}) ++
          [phase("Rescue", %{responsible: %{person: "ana"}})]
      )

      {_case_id, review} = at_review(w)

      {:ok, result} =
        update(w, "marta", review, %{assign: ["ana"], state: :blocked, reason: "Help."}, %{
          key: "pedro",
          key_id: "pedro",
          available: ["pedro"]
        })

      next = result.case.next_work_id
      assert [%{to: "ana"}] = handoffs(w, next)
    end

    test "WF30 a handoff to a person leaves the work blocked" do
      w = world()
      workflow!(w, blocking(%{blocked_handoff: %{person: "ana"}}))
      {case_id, review} = at_review(w)
      result = block!(w, "pedro", review)

      assert %{to: "ana", status: :sent} in result.handoffs
      assert work(w, review).state == :blocked

      assert Enum.any?(handoffs(w, review), fn h ->
               h.to == "ana" and hd(h.messages).text =~ "No data."
             end)

      assert %{blocked: true, waits_for: %{people: ["ana"]}} = case!(w, "marta", case_id)
    end

    test "WF30 a handoff to a role goes to the role" do
      w = world()
      workflow!(w, blocking(%{blocked_handoff: %{role: "role:lead"}}))
      {case_id, review} = at_review(w)
      result = block!(w, "pedro", review)

      assert %{to: "role:lead", status: :sent} in result.handoffs
      assert %{waits_for: %{role: "role:lead"}} = case!(w, "marta", case_id)
    end

    test "WF30 a target that cannot see the area leaves it to the owner" do
      w = world()

      workflow!(
        w,
        [
          phase("Review", %{
            responsible: %{person: "marta"},
            blocked_handoff: %{person: "pedro"}
          })
        ],
        "secret",
        "marta"
      )

      {:ok, started} = Start.run(w.d, "marta", %{request_id: req(), area: "secret", name: "S"})
      take!(w, "marta", started.work_id)
      result = block!(w, "marta", started.work_id)

      refute Enum.any?(result.handoffs, &(&1.to == "pedro"))
      refute Enum.any?(handoffs(w, started.work_id), &(&1.to == "pedro"))
      assert %{waits_for: %{role: "role:partner"}} = case!(w, "marta", started.case_id)
    end
  end

  describe "the event of a block" do
    defp events(w), do: w.d.events.read_after(w.d.scope, 0, 500) |> Enum.map(& &1.event)

    defp blocked_events(w), do: Enum.filter(events(w), &(&1.type == "CaseBlocked"))

    # `via` and `via_id` (the key that acted) are on the events of every module
    defp told(event), do: Map.drop(event.data, [:via, :via_id, :human])

    defp position(w, type), do: Enum.find_index(events(w), &(&1.type == type))

    test "WF37 an exit writes one CaseBlocked with its reason, route and target, before the advance" do
      w = world()

      workflow!(
        w,
        blocking(%{blocked_exit: "Rescue"}) ++
          [phase("Rescue", %{responsible: %{person: "ana"}})]
      )

      {case_id, review} = at_review(w)
      cmd = %{request_id: req(), id: review, state: :blocked, reason: "No data."}
      {:ok, _} = Works.Update.run(w.d, "pedro", cmd, key("pedro"))
      {:ok, _} = Works.Update.run(w.d, "pedro", cmd, key("pedro"))

      assert [event] = blocked_events(w)
      assert event.stream == "case:#{case_id}"
      assert event.area == "projects"
      assert told(event) == %{phase: "Review", reason: "No data.", route: :exit, to: "Rescue"}

      after_block = events(w) |> Enum.drop(position(w, "CaseBlocked")) |> Enum.map(& &1.type)
      assert "CaseAdvanced" in after_block

      frozen =
        Path.join(__DIR__, "../../fixtures/events/knowledge.case_blocked.json")
        |> File.read!()
        |> JSON.decode!()

      assert event |> told() |> Map.keys() |> Enum.map(&Atom.to_string/1) |> Enum.sort() ==
               frozen["data"]
    end

    test "WF37 with an exit nobody can do, CaseBlocked is written before CaseStalled" do
      w = world()

      workflow!(
        w,
        [
          phase("Review", %{responsible: %{person: "marta"}, blocked_exit: "Rescue"}),
          phase("Rescue", %{})
        ],
        "secret",
        "marta"
      )

      {:ok, started} = Start.run(w.d, "marta", %{request_id: req(), area: "secret", name: "S"})
      take!(w, "marta", started.work_id)
      block!(w, "marta", started.work_id)

      assert [%{data: %{route: :exit, to: "Rescue", phase: "Review"}}] = blocked_events(w)
      assert position(w, "CaseBlocked") < position(w, "CaseStalled")
    end

    test "WF37 a handoff writes one CaseBlocked with its reason and route" do
      w = world()
      workflow!(w, blocking(%{blocked_handoff: %{person: "ana"}}))
      {_case_id, review} = at_review(w)
      block!(w, "pedro", review)

      assert [event] = blocked_events(w)
      assert told(event) == %{phase: "Review", reason: "No data.", route: :handoff}
      assert notices(w, "Caso bloqueado") == []
    end

    test "WF37 a phase with no route writes one CaseBlocked with its reason and route" do
      w = world()
      workflow!(w, blocking(%{}))
      {_case_id, review} = at_review(w)
      block!(w, "pedro", review)

      assert [event] = blocked_events(w)
      assert told(event) == %{phase: "Review", reason: "No data.", route: :none}
      assert [%{recipient: "role:partner"}] = notices(w, "Caso bloqueado")
    end

    test "WF37 the history of the area shows neither the block nor its reason" do
      w = world()
      workflow!(w, blocking(%{}))
      {_case_id, review} = at_review(w)
      block!(w, "pedro", review)

      assert {:ok, history} =
               Tejente.Knowledge.History.Application.History.run(w.d, "marta", %{
                 area: "projects"
               })

      refute inspect(history) =~ "CaseBlocked"
      refute inspect(history) =~ "No data."
    end
  end

  describe "what a case says" do
    test "WF31 who it waits for, and nothing of areas the reader does not see" do
      w = world()
      workflow!(w, timed())
      %{case_id: case_id} = start!(w)

      assert {:ok, %{cases: [%{waits_for: %{people: ["pedro"]}}]}} = Search.run(w.d, "marta", %{})

      assert %{diagram: %{name: "Flow", phases: [%{name: "Draft"}, %{name: "Send"}]}} =
               Get.run(w.d, "marta", %{id: case_id, with_diagram: true}) |> elem(1)

      workflow!(w, [phase("Sign", %{responsible: %{person: "marta"}})], "secret", "marta")
      {:ok, hidden} = Start.run(w.d, "marta", %{request_id: req(), area: "secret", name: "Top"})

      assert {:ok, %{total: 1}} = Search.run(w.d, "pedro", %{})

      assert {:error, %{code: :not_found}} =
               Get.run(w.d, "pedro", %{id: hidden.case_id, with_diagram: true})
    end
  end
end
