defmodule Tejente.Knowledge.WorkflowEventsTest do
  # WF38 and MC37: what the feed of MCP events gives of workflows and cases, by area or by case.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.{Attach, Cancel, Resume, Start}
  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.History.Application.ListEvents
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Subscriptions.Application.Subscribe
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.Archive
  alias Tejente.Knowledge.Workflows.Application.Propose, as: ProposeWorkflow
  alias Tejente.Knowledge.Workflows.Application.Revise

  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    Fixture.setup(areas: Fixture.areas() ++ [secret])
  end

  defp phases(person) do
    [
      %{
        name: "Draft",
        responsible: %{person: person},
        closes: "c",
        work_title: "Draft {case}",
        next: "Review"
      },
      %{
        name: "Review",
        responsible: %{person: person},
        closes: "c",
        work_title: "Review {case}",
        blocked_exit: "Draft"
      }
    ]
  end

  # the phases are for who proposes: they must see the area
  defp propose!(w, who, area \\ "projects") do
    {:ok, created} =
      ProposeWorkflow.run(w.d, who, %{
        request_id: req(),
        area: area,
        name: "Secret recipe",
        phases: phases(who)
      })

    created
  end

  defp decide!(w, created, action, extra \\ %{}) do
    cmd =
      Map.merge(%{request_id: req(), ids: [created.version_id], action: action}, extra)

    {:ok, %{results: [%{ok: true}]}} = Decide.run(w.d, "marta", cmd)
  end

  defp workflow!(w, who \\ "pedro", area \\ "projects") do
    created = propose!(w, who, area)
    decide!(w, created, :approve)
    created
  end

  defp start!(w, name \\ "Acme", area \\ "projects") do
    {:ok, started} = Start.run(w.d, "marta", %{request_id: req(), area: area, name: name})
    started
  end

  defp key, do: %{key: "pedro", key_id: "pedro", available: ["pedro"]}

  defp close!(w, id) do
    cmd = %{request_id: req(), id: id, outcome: :done, reason: "Ready."}
    {:ok, result} = Works.Close.run(w.d, "pedro", cmd, key())
    result.case.next_work_id
  end

  defp block!(w, id) do
    for fields <- [%{state: :in_progress}, %{state: :blocked, reason: "Bid ceiling."}] do
      {:ok, _} =
        Works.Update.run(w.d, "pedro", Map.merge(%{request_id: req(), id: id}, fields), key())
    end
  end

  defp head(w) do
    {:ok, %{cursor: cursor}} =
      ListEvents.run(w.d, "marta", %{kind: :workflow, target: %{area: "projects"}})

    cursor
  end

  defp list(w, who, target, cursor, extra \\ %{}) do
    cmd = Map.merge(%{kind: :workflow, target: target, cursor: cursor}, extra)
    {:ok, result} = ListEvents.run(w.d, who, cmd)
    result
  end

  defp types(result), do: Enum.map(result.events, & &1.type)

  test "MC37 an area gives the changes of its workflow and its cases, in order, without texts" do
    w = world()
    cursor = head(w)
    created = workflow!(w)
    %{case_id: case_id, work_id: draft} = start!(w, "Client Acme")
    review = close!(w, draft)
    block!(w, review)

    {:ok, _} =
      Cancel.run(w.d, "marta", %{request_id: req(), id: case_id, reason: "Client left."})

    result = list(w, "pedro", %{area: "projects"}, cursor)

    assert types(result) ==
             ~w(WorkflowProposed WorkflowApproved CaseStarted CaseAdvanced CaseBlocked CaseAdvanced CaseCancelled)

    [proposed, approved, started, advanced, blocked | _] = result.events

    for event <- [proposed, approved] do
      assert event.workflow == created.workflow_id
      refute event[:case]
      refute event[:phase]
    end

    assert %{workflow: workflow, case: ^case_id, phase: "Draft", claim: nil} = started
    assert workflow == created.workflow_id
    assert %{phase: "Review"} = advanced
    assert %{phase: "Review", area: "projects", at: %DateTime{}} = blocked

    refute inspect(result) =~ "Bid ceiling"
    refute inspect(result) =~ "Client"
    refute inspect(result) =~ "Secret recipe"
  end

  test "MC37 a case gives only what happens to that case" do
    w = world()
    workflow!(w)
    cursor = head(w)
    %{case_id: first, work_id: draft} = start!(w, "First")
    %{case_id: second} = start!(w, "Second")
    close!(w, draft)

    one = list(w, "pedro", %{case: first}, cursor)
    assert types(one) == ~w(CaseStarted CaseAdvanced)
    assert Enum.all?(one.events, &(&1.case == first))
    assert types(list(w, "pedro", %{case: second}, cursor)) == ~w(CaseStarted)
  end

  test "MC37 a case hanging something is not told" do
    w = world()
    workflow!(w)
    %{case_id: case_id} = start!(w)

    {:ok, %{claim_id: claim}} =
      Propose.run(w.d, "marta", Fixture.cmd(area: "projects", text: "A minute."))

    cursor = head(w)

    {:ok, %{attached: true}} =
      Attach.run(w.d, "marta", %{
        request_id: req(),
        id: case_id,
        target: %{type: :claim, id: claim}
      })

    assert list(w, "marta", %{case: case_id}, cursor).events == []
  end

  test "MC37 a stalled and a resumed case are told" do
    w = world()
    workflow!(w)
    %{case_id: case_id, work_id: draft} = start!(w)
    cursor = head(w)

    {:ok, _} =
      Works.Close.run(
        w.d,
        "pedro",
        %{request_id: req(), id: draft, outcome: :rejected, reason: "No."},
        key()
      )

    {:ok, _} = Resume.run(w.d, "marta", %{request_id: req(), id: case_id})

    assert [%{type: "CaseResumed", phase: "Draft"}] =
             list(w, "pedro", %{case: case_id}, cursor).events
  end

  test "MC37 who does not see the area gets nothing of it, nor of its cases" do
    w = world()
    workflow!(w, "marta", "secret")

    {:ok, %{case_id: case_id}} =
      Start.run(w.d, "marta", %{request_id: req(), area: "secret", name: "S"})

    assert list(w, "pedro", %{area: "secret"}, 0).events == []
    assert list(w, "pedro", %{case: case_id}, 0).events == []
    assert list(w, "pedro", %{case: "case_none"}, 0).events == []
    refute list(w, "marta", %{case: case_id}, 0).events == []
  end

  test "WF38 a version that waits is told only to its author and who approves" do
    w = world()
    cursor = head(w)
    created = propose!(w, "pedro")

    for who <- ["pedro", "marta"],
        do: assert(types(list(w, who, %{area: "projects"}, cursor)) == ["WorkflowProposed"])

    assert list(w, "ana", %{area: "projects"}, cursor).events == []

    decide!(w, created, :reject, %{reason: "Not yet."})

    assert types(list(w, "pedro", %{area: "projects"}, cursor)) ==
             ~w(WorkflowProposed WorkflowRejected)

    assert list(w, "ana", %{area: "projects"}, cursor).events == []
  end

  test "WF38 nor is a pending change of an approved workflow, or its rejection, told to others" do
    w = world()
    created = workflow!(w)
    cursor = head(w)

    {:ok, pending} =
      Revise.run(w.d, "pedro", %{request_id: req(), id: created.workflow_id, name: "Other"})

    decide!(w, pending, :reject, %{reason: "Not yet."})

    assert types(list(w, "pedro", %{area: "projects"}, cursor)) ==
             ~w(WorkflowProposed WorkflowRejected)

    assert list(w, "ana", %{area: "projects"}, cursor).events == []
  end

  test "WF38 archiving a workflow that never had an approved version tells others nothing" do
    w = world()
    cursor = head(w)
    created = propose!(w, "pedro")

    {:ok, _} =
      Archive.run(w.d, "marta", %{request_id: req(), id: created.workflow_id, reason: "No."})

    assert types(list(w, "pedro", %{area: "projects"}, cursor)) ==
             ~w(WorkflowProposed WorkflowArchived)

    assert list(w, "ana", %{area: "projects"}, cursor).events == []
  end

  test "WF38 once a version is approved, whoever sees the area is told of it and of its archive" do
    w = world()
    cursor = head(w)
    created = workflow!(w)

    {:ok, _} =
      Archive.run(w.d, "marta", %{request_id: req(), id: created.workflow_id, reason: "No."})

    assert types(list(w, "ana", %{area: "projects"}, cursor)) ==
             ~w(WorkflowProposed WorkflowApproved WorkflowArchived)
  end

  test "MC37 a CaseBlocked written before it carried a reason is still read" do
    w = world()
    workflow!(w)
    %{case_id: case_id} = start!(w)
    cursor = head(w)

    old = %{
      id: "event_old",
      type: "CaseBlocked",
      at: ~U[2026-12-01 10:00:00Z],
      actor: "pedro",
      area: "projects",
      stream: "case:#{case_id}",
      data: %{phase: "Draft"}
    }

    :ok = w.d.uow.in_area(w.d.scope, "projects", &w.d.events.append(&1, [old]))

    assert [%{type: "CaseBlocked", phase: "Draft", case: ^case_id}] =
             list(w, "pedro", %{case: case_id}, cursor).events
  end

  test "MC34 says more may wait when it stopped at its limit" do
    w = world()
    workflow!(w)
    cursor = head(w)
    start!(w, "First")
    start!(w, "Second")

    assert %{events: [_], has_more: true} =
             first = list(w, "pedro", %{area: "projects"}, cursor, %{limit: 1})

    assert %{events: [_], has_more: false} =
             list(w, "pedro", %{area: "projects"}, first.cursor)
  end

  test "MC37 a claim subscription to the area gets no notice of a case" do
    w = world()

    {:ok, _} =
      Subscribe.run(w.d, "rosa", %{request_id: req(), target: %{area: "projects"}})

    workflow!(w)
    %{work_id: draft} = start!(w)
    review = close!(w, draft)
    block!(w, review)

    assert Enum.filter(w.d.outbox.pending(w.d.scope, 100), &(&1.recipient == "rosa")) == []
  end
end
