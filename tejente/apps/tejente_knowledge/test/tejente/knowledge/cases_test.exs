defmodule Tejente.Knowledge.CasesTest do
  @moduledoc "WF12–WF22 (ADR-081): a case run phase by phase, in a world the test creates."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.{Attach, Cancel, Get, Search, Start, Status}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Handoffs.Application.Acknowledge
  alias Tejente.Knowledge.Pending.Application.Pending
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Env
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.{Archive, Propose, Revise}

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

  defp phases(review \\ %{role: "role:lead"}) do
    [
      %{
        name: "Draft",
        responsible: %{agent_of: "pedro"},
        closes: "A draft offer",
        work_title: "Draft the offer for {case}",
        work_description: "For {case}.",
        next: "Review"
      },
      %{
        name: "Review",
        responsible: review,
        closes: "Is it good to send?",
        work_title: "Review the offer for {case}",
        requires_approval: true,
        branches: [%{answer: "yes", to: "Send"}, %{answer: "no", to: "Rework"}]
      },
      %{
        name: "Rework",
        responsible: %{agent_of: "pedro"},
        closes: "The fixes",
        work_title: "Rework the offer for {case}",
        next: "Send"
      },
      %{
        name: "Send",
        responsible: %{person: "ana"},
        closes: "Sent to the client",
        work_title: "Send the offer to {case}"
      }
    ]
  end

  defp approve!(w, id) do
    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [id], action: :approve})
  end

  defp workflow!(w, phases \\ phases()) do
    {:ok, created} =
      Propose.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "Proposals",
        phases: phases
      })

    approve!(w, created.version_id)
    created
  end

  defp start!(w, who \\ "marta", name \\ "Acme") do
    {:ok, started} = Start.run(w.d, who, %{request_id: req(), area: "projects", name: name})
    started
  end

  defp key(id), do: %{key: id, key_id: id, available: [id]}
  defp decider(id), do: Map.put(key(id), :decide, true)

  defp close(w, who, work_id, extra \\ %{}, opts \\ nil) do
    cmd =
      Map.merge(
        %{request_id: req(), id: work_id, outcome: :done, reason: "Ready."},
        extra
      )

    Works.Close.run(w.d, who, cmd, opts || key(who))
  end

  defp close!(w, who, work_id, extra \\ %{}, opts \\ nil) do
    {:ok, result} = close(w, who, work_id, extra, opts)
    result
  end

  defp take(w, who, work_id),
    do:
      Works.Update.run(w.d, who, %{request_id: req(), id: work_id, state: :in_progress}, key(who))

  defp work!(w, who, id) do
    {:ok, work} = Works.Get.run(w.d, who, %{id: id})
    work
  end

  defp case!(w, who, id) do
    {:ok, found} = Get.run(w.d, who, %{id: id})
    found
  end

  defp handoffs(w, about) do
    w.d.scope |> w.d.handoffs.list() |> Enum.filter(&(&1.anchor == %{type: :work, id: about}))
  end

  defp works(w), do: w.d.work.list(w.d.scope, %{})

  defp pending_works(w, who) do
    {:ok, result} = Pending.run(w.d, who, %{types: [:work]}, pending_opts(who))
    result |> Map.get(:groups, []) |> Enum.flat_map(& &1.items) |> Enum.map(& &1.id)
  end

  defp pending_opts(who),
    do: %{
      key: who,
      key_id: who,
      available: [who],
      permissions: ["knowledge.work.read", "knowledge.handoff.read"]
    }

  # draft done by pedro, review taken by lead
  defp at_review(w) do
    started = start!(w)
    %{case: %{next_work_id: review}} = close!(w, "pedro", started.work_id)
    {:ok, _} = take(w, "lead", review)
    {started, review}
  end

  describe "case-start" do
    test "WF12 creates the work of the first phase, with the name and its handoff" do
      w = world()
      workflow!(w)

      started = start!(w)

      assert %{phase: "Draft", work_id: work_id, handoffs: [%{to: "pedro", status: :sent}]} =
               started

      work = work!(w, "pedro", work_id)
      assert work.title == "Draft the offer for Acme"
      assert work.description == "For Acme."
      assert work.acceptance == "A draft offer"
      assert work.assignees == ["pedro"]
      assert work.case_id == started.case_id
      assert work.phase == "Draft"
      assert work.visit == 1
      assert [%{to: "pedro", sender: "marta"}] = handoffs(w, work_id)
      assert %{state: :open, phase: "Draft", version: 1} = case!(w, "pedro", started.case_id)
    end

    test "WF12 the same request answers the same and creates nothing twice" do
      w = world()
      workflow!(w)
      cmd = %{request_id: req(), area: "projects", name: "Acme"}

      {:ok, first} = Start.run(w.d, "marta", cmd)
      {:ok, second} = Start.run(w.d, "marta", cmd)

      assert first.case_id == second.case_id
      assert length(works(w)) == 1
      assert length(handoffs(w, first.work_id)) == 1
    end

    test "WF12 only an approved version of an active workflow starts a case" do
      w = world()
      cmd = fn -> %{request_id: req(), area: "projects", name: "Acme"} end
      assert {:error, %{code: :not_found}} = Start.run(w.d, "marta", cmd.())

      {:ok, pending} =
        Propose.run(w.d, "pedro", %{
          request_id: req(),
          area: "projects",
          name: "Secret draft",
          phases: phases()
        })

      assert {:error, %{code: :not_found, message: message}} = Start.run(w.d, "pedro", cmd.())
      refute message =~ "Secret draft"

      approve!(w, pending.version_id)

      {:ok, _} =
        Archive.run(w.d, "marta", %{request_id: req(), id: pending.workflow_id, reason: "Old"})

      assert {:error, %{code: :not_found}} = Start.run(w.d, "marta", cmd.())
      assert works(w) == []
    end

    test "WF12 nothing is created when the first responsible cannot see the area" do
      w = world()

      {:ok, created} =
        Propose.run(w.d, "marta", %{
          request_id: req(),
          area: "secret",
          name: "Hidden",
          phases: [
            %{
              name: "Draft",
              responsible: %{person: "pedro"},
              closes: "c",
              work_title: "t"
            }
          ]
        })

      approve!(w, created.version_id)

      assert {:error, %{code: :responsible_unavailable, message: message}} =
               Start.run(w.d, "marta", %{request_id: req(), area: "secret", name: "Acme"})

      assert message =~ "Draft"
      assert works(w) == []
      assert {:ok, %{total: 0}} = Search.run(w.d, "marta", %{})
    end

    test "WF12 who only reads or does not see the area starts none" do
      w = world()
      workflow!(w)

      assert {:error, %{code: :area_not_found}} =
               Start.run(w.d, "pedro", %{request_id: req(), area: "secret", name: "Acme"})
    end
  end

  describe "advance" do
    test "WF13 WF14 the four phases run to the end, each with its handoff" do
      w = world()
      workflow!(w)
      started = start!(w)

      first = close!(w, "pedro", started.work_id)
      assert %{case: %{phase: "Review", next_work_id: review, state: :open}} = first
      assert [%{to: "role:lead", status: :sent}] = first.handoffs
      assert [%{to: "role:lead", sender: "pedro"}] = handoffs(w, review)
      assert work!(w, "lead", review).assignees == []
      assert work!(w, "lead", review).role == "role:lead"

      {:ok, _} = take(w, "lead", review)
      second = close!(w, "lead", review, %{branch: "yes"}, decider("lead"))
      assert %{case: %{phase: "Send", next_work_id: send}} = second
      assert [%{to: "ana", status: :sent}] = second.handoffs

      last = close!(w, "ana", send)
      assert %{case: %{state: :done}} = last
      refute last.case[:next_work_id]

      done = case!(w, "pedro", started.case_id)
      assert done.state == :done
      assert done.ended_at
      assert Enum.map(done.steps, & &1.phase) == ["Draft", "Review", "Send"]
      assert Enum.map(done.steps, & &1.closed_by) == ["pedro", "lead", "ana"]
      assert Enum.all?(done.steps, &(is_integer(&1.duration_seconds) and &1.outcome == :done))
    end

    test "WF14 `yes` and `no` lead to two different works" do
      w = world()
      workflow!(w)

      {_, yes_review} = at_review(w)
      %{case: yes} = close!(w, "lead", yes_review, %{branch: "yes"}, decider("lead"))
      {_, no_review} = at_review(w)
      %{case: no} = close!(w, "lead", no_review, %{branch: "no"}, decider("lead"))

      assert {yes.phase, no.phase} == {"Send", "Rework"}
      assert yes.next_work_id != no.next_work_id
      assert work!(w, "ana", yes.next_work_id).title == "Send the offer to Acme"
      assert work!(w, "pedro", no.next_work_id).title == "Rework the offer for Acme"
    end

    test "WF14 the branch is asked for, and nothing is closed without it" do
      w = world()
      workflow!(w)
      {_, review} = at_review(w)

      assert {:error, %{code: :branch_required}} =
               close(w, "lead", review, %{}, decider("lead"))

      assert work!(w, "lead", review).state == :in_progress
      assert work!(w, "lead", review).case.branches == ["yes", "no"]
    end

    test "WF14 a work of no case takes no branch" do
      w = world()

      {:ok, %{work_id: id}} =
        Works.Create.run(w.d, "marta", %{request_id: req(), area: "projects", title: "Plain"})

      assert {:error, %{code: :invalid_input}} = close(w, "marta", id, %{branch: "yes"})
    end

    test "WF13 closing again creates no other work" do
      w = world()
      workflow!(w)
      started = start!(w)
      cmd = %{request_id: req(), id: started.work_id, outcome: :done, reason: "Ready."}

      {:ok, first} = Works.Close.run(w.d, "pedro", cmd, key("pedro"))
      {:ok, again} = Works.Close.run(w.d, "pedro", cmd, key("pedro"))

      assert first.case == again.case
      assert {:error, %{code: :invalid_transition}} = close(w, "pedro", started.work_id)
      assert length(works(w)) == 2
      assert length(handoffs(w, first.case.next_work_id)) == 1
    end

    test "WF13 closings at the same time create one next work" do
      w = world()
      workflow!(w)

      for _ <- 1..10 do
        started = start!(w)

        results =
          1..4
          |> Task.async_stream(fn _ -> close(w, "pedro", started.work_id) end, max_concurrency: 4)
          |> Enum.map(fn {:ok, result} -> result end)

        assert Enum.count(results, &match?({:ok, _}, &1)) == 1
        assert [_first, next] = case!(w, "marta", started.case_id).steps
        assert length(works(w) |> Enum.filter(&(&1.case_id == started.case_id))) == 2
        assert next.phase == "Review"
      end
    end

    test "WF13 rejected or obsolete leaves the case on its phase" do
      w = world()
      workflow!(w)

      for outcome <- [:rejected, :obsolete] do
        started = start!(w)
        result = close!(w, "pedro", started.work_id, %{outcome: outcome})
        assert %{case: %{state: :open, phase: "Draft"}} = result
        refute result.case[:next_work_id]

        assert [%{phase: "Draft", outcome: ^outcome}] =
                 case!(w, "marta", started.case_id).steps
      end

      assert length(works(w)) == 2
    end
  end

  describe "role phases" do
    test "WF15 one holder takes it; another key is refused while the lease lives" do
      w = world()
      workflow!(w)
      started = start!(w)
      %{case: %{next_work_id: review}} = close!(w, "pedro", started.work_id)

      assert review in pending_works(w, "lead")
      assert review in pending_works(w, "lead2")
      refute review in pending_works(w, "ana")

      assert {:error, %{code: :forbidden}} = take(w, "ana", review)
      {:ok, _} = take(w, "lead", review)

      assert %{assignees: ["lead"], state: :in_progress, claim: %{by: "lead"}} =
               work!(w, "lead", review)

      assert {:error, %{code: :work_claimed}} = take(w, "lead2", review)
      # a second agent of the same person, who offers both
      second = %{key("lead-second-agent") | available: ["lead", "lead-second-agent"]}

      assert {:error, %{code: :work_claimed}} =
               Works.Update.run(
                 w.d,
                 "lead",
                 %{request_id: req(), id: review, state: :in_progress},
                 second
               )

      refute review in pending_works(w, "lead2")
    end

    test "WF15 after the lease another holder takes it, and `open` gives it back to the role" do
      w = world()
      workflow!(w)
      {_, review} = at_review(w)

      Env.update(w.env, &Map.update!(&1, :clock, fn at -> DateTime.add(at, 3601) end))
      assert review in pending_works(w, "lead2")
      {:ok, _} = take(w, "lead2", review)
      assert work!(w, "lead2", review).assignees == ["lead2"]

      {:ok, _} =
        Works.Update.run(
          w.d,
          "lead2",
          %{request_id: req(), id: review, state: :open},
          key("lead2")
        )

      assert %{assignees: [], state: :open, claim: nil, role: "role:lead"} =
               work!(w, "lead", review)

      {:ok, _} = take(w, "lead", review)
    end

    test "WF15 acknowledging the handoff of the role takes the work" do
      w = world()
      workflow!(w)
      started = start!(w)
      %{case: %{next_work_id: review}} = close!(w, "pedro", started.work_id)
      [handoff] = handoffs(w, review)

      {:ok, _} =
        Acknowledge.run(
          w.d,
          "lead",
          %{request_id: req(), handoff_id: handoff.id},
          key("lead")
        )

      assert %{assignees: ["lead"], state: :in_progress, claim: %{by: "lead"}} =
               work!(w, "lead", review)
    end
  end

  describe "a role work started by who does not hold the role" do
    # the area owner moves it to `in_progress`: unassigned, but held by her key
    defp held_unassigned(w) do
      workflow!(w)
      started = start!(w)
      %{case: %{next_work_id: review}} = close!(w, "pedro", started.work_id)
      {:ok, _} = take(w, "marta", review)
      assert %{assignees: [], claim: %{by: "marta"}} = work!(w, "marta", review)
      review
    end

    defp ack(w, who, review) do
      [handoff] = handoffs(w, review)

      Acknowledge.run(w.d, who, %{request_id: req(), handoff_id: handoff.id}, key(who))
    end

    test "WF15 `update` does not take it from the live claim" do
      w = world()
      review = held_unassigned(w)

      assert {:error, %{code: :work_claimed}} = take(w, "lead", review)
      assert %{assignees: [], claim: %{by: "marta"}} = work!(w, "lead", review)
    end

    test "WF15 acknowledging the handoff leaves it as it is" do
      w = world()
      review = held_unassigned(w)

      assert {:ok, _} = ack(w, "lead", review)
      assert %{assignees: [], claim: %{by: "marta"}} = work!(w, "lead", review)
    end

    test "WF15 `pending` does not offer it" do
      w = world()
      review = held_unassigned(w)

      refute review in pending_works(w, "lead")
    end

    test "WF15 once the lease lapses it is offered and taken again" do
      w = world()
      review = held_unassigned(w)
      Env.update(w.env, &Map.update!(&1, :clock, fn at -> DateTime.add(at, 3601) end))

      assert review in pending_works(w, "lead")
      assert {:ok, _} = ack(w, "lead", review)
      assert %{assignees: ["lead"], claim: %{by: "lead"}} = work!(w, "lead", review)
    end
  end

  describe "approval" do
    test "WF16 a key without decide cannot close the phase, whatever the outcome" do
      w = world()
      workflow!(w)
      {_, review} = at_review(w)

      for outcome <- [:done, :rejected, :obsolete] do
        extra =
          if outcome == :done, do: %{outcome: outcome, branch: "yes"}, else: %{outcome: outcome}

        assert {:error, %{code: :approval_required}} = close(w, "lead", review, extra)
      end

      assert work!(w, "lead", review).state == :in_progress
    end

    test "WF16 the approver and when are in the history of the work and the case" do
      w = world()
      workflow!(w)
      {started, review} = at_review(w)
      close!(w, "lead", review, %{branch: "yes"}, decider("lead"))

      work = work!(w, "lead", review)
      assert %{approved_by: "lead", approved_at: %DateTime{}} = work.result
      assert Enum.any?(work.history, &match?(%{kind: :approved, by: "lead"}, &1))

      done = case!(w, "lead", started.case_id)

      assert %{approved_by: "lead", approved_at: %DateTime{}} =
               Enum.find(done.steps, &(&1.phase == "Review"))

      assert Enum.any?(done.history, &match?(%{kind: :approved, by: "lead"}, &1))
    end
  end

  describe "a responsible who cannot see the area" do
    test "WF17 the closing stands, nothing is created and the owner is told" do
      w = world()
      workflow!(w, phases(%{person: "lead2"}))
      started = start!(w)

      # the responsible leaves after the version was approved
      Env.update_net(w.d.scope, fn net -> update_in(net.actors, &Map.delete(&1, "lead2")) end)

      result = close!(w, "pedro", started.work_id)

      assert %{state: :done, case: %{state: :open, phase: "Draft"} = c} = result
      refute c[:next_work_id]
      assert c.stalled.phase == "Review"
      assert length(works(w)) == 1

      assert [%{to: "role:partner"}] =
               Enum.filter(handoffs(w, started.work_id), &(&1.to == "role:partner"))

      assert case!(w, "marta", started.case_id).stalled.phase == "Review"
    end

    test "WF17 a role nobody who sees the area holds stalls the case" do
      w = world()
      workflow!(w)
      started = start!(w)

      Env.update_net(w.d.scope, fn net ->
        update_in(net.actors, &Map.drop(&1, ["lead", "lead2"]))
      end)

      assert %{case: %{stalled: %{phase: "Review"}}} = close!(w, "pedro", started.work_id)
      assert length(works(w)) == 1
    end
  end

  test "WF18 a case keeps the version it was born with" do
    w = world()
    created = workflow!(w)
    started = start!(w)

    {:ok, revised} =
      Revise.run(w.d, "pedro", %{
        request_id: req(),
        id: created.workflow_id,
        phases: [
          %{name: "Draft", responsible: %{person: "ana"}, closes: "new", work_title: "New"}
        ]
      })

    approve!(w, revised.version_id)

    assert %{case: %{phase: "Review"}} = close!(w, "pedro", started.work_id)
    assert case!(w, "marta", started.case_id).version == 1
    assert work!(w, "pedro", start!(w).work_id).title == "New"
  end

  test "WF18 a running case goes on after its workflow is archived" do
    w = world()
    created = workflow!(w)
    started = start!(w)

    {:ok, _} =
      Archive.run(w.d, "marta", %{request_id: req(), id: created.workflow_id, reason: "Old"})

    assert %{case: %{phase: "Review"}} = close!(w, "pedro", started.work_id)
  end

  describe "attach" do
    test "WF19 hangs what the actor sees, once, and shows each reader only what they see" do
      w = world()
      workflow!(w)
      started = start!(w)
      claim = Fixture.active_claim(w, area: "projects", text: "The offer has a discount.")

      attach = fn who ->
        Attach.run(w.d, who, %{
          request_id: req(),
          id: started.case_id,
          target: %{type: :claim, id: claim}
        })
      end

      assert {:ok, _} = attach.("pedro")
      assert {:ok, _} = attach.("pedro")

      assert [%{type: :claim, id: ^claim, by: "pedro"}] =
               case!(w, "ana", started.case_id).attachments

      assert {:error, %{code: :link_not_found}} =
               Attach.run(w.d, "pedro", %{
                 request_id: req(),
                 id: started.case_id,
                 target: %{type: :claim, id: "claim_missing"}
               })
    end
  end

  describe "cancel" do
    test "WF20 the starter cancels with a reason and no open work of the case is left" do
      w = world()
      workflow!(w)
      started = start!(w, "pedro")

      assert {:error, %{code: :forbidden}} =
               Cancel.run(w.d, "ana", %{request_id: req(), id: started.case_id, reason: "No."})

      assert {:error, %{code: :reason_required}} =
               Cancel.run(w.d, "pedro", %{request_id: req(), id: started.case_id, reason: " "})

      {:ok, %{closed: [closed]}} =
        Cancel.run(w.d, "pedro", %{request_id: req(), id: started.case_id, reason: "Client left"})

      assert closed == started.work_id
      assert Enum.all?(works(w), &(&1.state == :obsolete))
      assert %{state: :cancelled, reason: "Client left"} = case!(w, "ana", started.case_id)

      assert {:error, %{code: :invalid_transition}} =
               Cancel.run(w.d, "pedro", %{request_id: req(), id: started.case_id, reason: "Again"})
    end

    test "WF20 the owner of the area cancels a case somebody else started" do
      w = world()
      workflow!(w)
      started = start!(w, "pedro")

      assert {:ok, _} =
               Cancel.run(w.d, "marta", %{request_id: req(), id: started.case_id, reason: "Stop."})
    end
  end

  describe "search and status" do
    test "WF21 lists, pages and counts the cases by phase" do
      w = world()
      created = workflow!(w)
      one = start!(w, "marta", "Acme")
      two = start!(w, "marta", "Globex")
      close!(w, "pedro", two.work_id)

      assert {:ok, %{total: 2, cases: [first], next_cursor: cursor}} =
               Search.run(w.d, "pedro", %{limit: 1})

      assert {:ok, %{cases: [second], next_cursor: nil}} =
               Search.run(w.d, "pedro", %{limit: 1, cursor: cursor})

      assert Enum.sort([first.id, second.id]) == Enum.sort([one.case_id, two.case_id])
      assert {:ok, %{total: 1}} = Search.run(w.d, "pedro", %{text: "glob"})
      assert {:ok, %{total: 0}} = Search.run(w.d, "pedro", %{states: [:done]})

      assert {:ok, %{workflows: [status]}} = Status.run(w.d, "pedro", %{})

      assert %{workflow_id: id, open: 2, done: 0, cancelled: 0, stalled: 0, phases: phases} =
               status

      assert id == created.workflow_id
      assert phases == %{"Draft" => 1, "Review" => 1}
    end
  end

  test "WF22 who does not see the area gets the answers of a case that does not exist" do
    w = world()

    {:ok, created} =
      Propose.run(w.d, "marta", %{
        request_id: req(),
        area: "secret",
        name: "Hidden",
        phases: [%{name: "Draft", responsible: %{person: "marta"}, closes: "c", work_title: "t"}]
      })

    approve!(w, created.version_id)

    {:ok, started} =
      Start.run(w.d, "marta", %{request_id: req(), area: "secret", name: "Takeover"})

    missing = Get.run(w.d, "pedro", %{id: "case_missing"})
    hidden = Get.run(w.d, "pedro", %{id: started.case_id})

    assert {:error, %{code: :not_found}} = missing
    assert {:error, %{code: :not_found}} = hidden

    for result <- [
          Cancel.run(w.d, "pedro", %{request_id: req(), id: started.case_id, reason: "x"}),
          Attach.run(w.d, "pedro", %{
            request_id: req(),
            id: started.case_id,
            target: %{type: :claim, id: "c"}
          })
        ] do
      assert {:error, %{code: :not_found}} = result
    end

    assert {:ok, %{total: 0}} = Search.run(w.d, "pedro", %{})
    assert {:ok, %{workflows: []}} = Status.run(w.d, "pedro", %{})
  end
end
