defmodule Tejente.Knowledge.CaseUpgradeTest do
  @moduledoc "WF55–WF64 (ADR-131): an open case moves to the approved version of its workflow."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.{Cancel, Get, Resume, Search, Start, Status, Upgrade}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Env
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.{Archive, Propose, Revise}

  @extra [
    %{id: "lead", kind: :person, roles: ["role:lead", "role:employee"]},
    %{id: "lead2", kind: :person, roles: ["role:lead", "role:employee"]},
    %{id: "clerk", kind: :person, roles: ["role:clerk", "role:employee"]}
  ]

  # raises when the lock asked for is the nth, counting down
  defmodule FailingUow do
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.UnitOfWork
    alias Tejente.Knowledge.Test.InMemory.UnitOfWork

    @impl true
    def in_area(scope, area, work), do: in_areas(scope, [area], work)

    @impl true
    def in_areas(scope, areas, work) do
      case Process.get(__MODULE__) do
        1 -> raise "boom"
        n -> Process.put(__MODULE__, n - 1)
      end

      UnitOfWork.in_areas(scope, areas, work)
    end
  end

  # the in-memory workflow store, counting its reads
  defmodule CountingWorkflows do
    @behaviour Tejente.Knowledge.Workflows.Domain.WorkflowStore
    alias Tejente.Knowledge.Test.InMemory.WorkflowStore, as: Store

    defp counted(value) do
      Process.put(__MODULE__, Process.get(__MODULE__, 0) + 1)
      value
    end

    @impl true
    def get(r, id), do: counted(Store.get(r, id))
    @impl true
    def list(r, f), do: counted(Store.list(r, f))
    @impl true
    def save(tx, w), do: Store.save(tx, w)
    @impl true
    def get_version(r, id), do: counted(Store.get_version(r, id))
    @impl true
    def versions(r, id), do: counted(Store.versions(r, id))
    @impl true
    def list_versions(r, f), do: counted(Store.list_versions(r, f))
    @impl true
    def save_version(tx, v), do: Store.save_version(tx, v)
  end

  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    Fixture.setup(areas: Fixture.areas() ++ [secret], actors: Fixture.actors() ++ @extra)
  end

  defp phase(name, responsible, extra \\ %{}),
    do:
      Map.merge(
        %{
          name: name,
          responsible: responsible,
          closes: "c #{name}",
          work_title: "#{name} {case}"
        },
        extra
      )

  defp approve!(w, id) do
    {:ok, %{results: [result]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [id], action: :approve})

    true = result.ok
    result
  end

  defp workflow!(w, phases) do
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

  defp revise!(w, workflow, phases) do
    {:ok, revised} =
      Revise.run(w.d, "pedro", %{request_id: req(), id: workflow.workflow_id, phases: phases})

    approve!(w, revised.version_id)
    revised.version_id
  end

  defp start!(w, name \\ "Acme") do
    {:ok, started} = Start.run(w.d, "marta", %{request_id: req(), area: "projects", name: name})
    started
  end

  defp key(id), do: %{key: id, key_id: id, available: [id]}

  defp close(w, who, work_id, extra \\ %{}, opts \\ nil) do
    cmd = Map.merge(%{request_id: req(), id: work_id, outcome: :done, reason: "Ready."}, extra)
    Works.Close.run(w.d, who, cmd, opts || key(who))
  end

  defp close!(w, who, work_id, extra \\ %{}, opts \\ nil) do
    {:ok, result} = close(w, who, work_id, extra, opts)
    result
  end

  defp work!(w, who, id) do
    {:ok, work} = Works.Get.run(w.d, who, %{id: id})
    work
  end

  defp case!(w, who, id) do
    {:ok, found} = Get.run(w.d, who, %{id: id})
    found
  end

  # what an upgrade writes, for the readers of a case whose version lacks a phase
  defp moved!(w, case_id, version_id) do
    w.d.uow.in_area(w.d.scope, "projects", fn tx ->
      c = w.d.cases.get(tx, case_id)
      :ok = w.d.cases.save(tx, %{c | version_id: version_id, version: 2})
    end)
  end

  describe "a phase the version no longer has" do
    setup do
      w = world()

      wf =
        workflow!(w, [
          phase("Draft", %{person: "pedro"}, %{requires_approval: true, next: "Send"}),
          phase("Send", %{person: "pedro"})
        ])

      started = start!(w)
      close!(w, "pedro", started.work_id, %{}, Map.put(key("pedro"), :decide, true))
      v2 = revise!(w, wf, [phase("Send", %{person: "pedro"})])
      moved!(w, started.case_id, v2)
      %{w: w, started: started}
    end

    test "WF55 work get answers its closed work, which asks for nothing", %{w: w, started: s} do
      work = work!(w, "pedro", s.work_id)
      assert work.state == :done

      assert work.case == %{
               id: s.case_id,
               phase: "Draft",
               branches: [],
               requires_approval: false
             }
    end

    test "WF55 closing it again is refused as final, not as an error", %{w: w, started: s} do
      assert {:error, %{code: :invalid_transition}} = close(w, "pedro", s.work_id)
    end

    test "WF55 a closed work asks for nothing, also when its phase still exists" do
      w = world()

      workflow!(w, [
        phase("Ask", %{person: "pedro"}, %{
          requires_approval: true,
          branches: [%{answer: "yes"}, %{answer: "no"}]
        })
      ])

      s = start!(w)

      assert %{branches: ["yes", "no"], requires_approval: true} =
               work!(w, "pedro", s.work_id).case

      close!(w, "pedro", s.work_id, %{branch: "yes"}, Map.put(key("pedro"), :decide, true))

      assert %{branches: [], requires_approval: false} = work!(w, "pedro", s.work_id).case
    end

    test "WF55 case-get shows the step of the gone phase", %{w: w, started: s} do
      assert [%{phase: "Draft", state: :done}, %{phase: "Send"}] =
               case!(w, "marta", s.case_id).steps
    end
  end

  # ── case-upgrade ──────────────────────────────────────────────────────────

  defp upgrade(w, who, cmd, opts \\ nil),
    do: Upgrade.run(w.d, who, Map.put_new_lazy(cmd, :request_id, &req/0), opts || key(who))

  defp upgrade!(w, who, cmd) do
    {:ok, result} = upgrade(w, who, cmd)
    result
  end

  defp take(w, who, work_id),
    do:
      Works.Update.run(w.d, who, %{request_id: req(), id: work_id, state: :in_progress}, key(who))

  defp update!(w, who, cmd) do
    {:ok, result} = Works.Update.run(w.d, who, Map.put(cmd, :request_id, req()), key(who))
    result
  end

  defp works(w), do: Enum.sort_by(w.d.work.list(w.d.scope, %{}), & &1.id)
  defp work_of(w, id), do: w.d.work.get(w.d.scope, id)
  defp stored(w, id), do: w.d.cases.get(w.d.scope, id)

  defp handoffs(w, work_id),
    do:
      w.d.scope |> w.d.handoffs.list() |> Enum.filter(&(&1.anchor == %{type: :work, id: work_id}))

  defp sent_to(w, work_id), do: w |> handoffs(work_id) |> Enum.map(& &1.to) |> Enum.sort()

  # everything a refusal or a preview must leave alone
  defp snapshot(w) do
    {works(w), w.d.cases.list(w.d.scope, %{}),
     w.d.scope |> w.d.handoffs.list() |> Enum.sort_by(& &1.id),
     w.d.events.read_after(w.d.scope, 0, 1000)}
  end

  defp member(w, id), do: Env.net(w.d.scope).actors[id]

  defp leaves(w, id),
    do: Env.update_net(w.d.scope, fn net -> update_in(net.actors, &Map.delete(&1, id)) end)

  defp returns(w, actor),
    do: Env.update_net(w.d.scope, fn net -> put_in(net.actors[actor.id], actor) end)

  defp two_phases(draft, extra \\ %{}),
    do: [
      phase("Draft", draft, Map.merge(%{next: "Send"}, extra)),
      phase("Send", %{person: "ana"})
    ]

  # a case on version 1 with its Draft work, and version 2 approved
  defp behind(v1, v2) do
    w = world()
    wf = workflow!(w, v1)
    started = start!(w)
    version_id = revise!(w, wf, v2)
    %{w: w, wf: wf, started: started, v2: version_id}
  end

  describe "case-upgrade of one case" do
    test "WF56 a case born in version 1 moves to 2, and closing opens the next phase of 2" do
      v2 = [
        phase("Draft", %{person: "pedro"}, %{next: "Check"}),
        phase("Check", %{person: "ana"})
      ]

      %{w: w, started: s, v2: v2_id} = behind(two_phases(%{person: "pedro"}), v2)

      result = upgrade!(w, "marta", %{id: s.case_id})

      assert %{status: :upgraded, from: 1, version: 2, phase: "Draft", handoffs: []} = result
      # its work may carry the text of the earlier version: the answer names it
      assert result.work_id == s.work_id
      assert %{version: 2, version_id: ^v2_id, phase: "Draft"} = stored(w, s.case_id)

      assert %{kind: :upgraded, by: "marta", detail: %{from: 1, to: 2}} =
               List.last(case!(w, "marta", s.case_id).history)

      assert %{case: %{phase: "Check", next_work_id: _}} = close!(w, "pedro", s.work_id)
    end

    test "WF56 a case already on the approved version is not an error and writes nothing" do
      w = world()
      workflow!(w, two_phases(%{person: "pedro"}))
      s = start!(w)
      before = snapshot(w)

      assert %{status: :already_current, version: 1} = upgrade!(w, "marta", %{id: s.case_id})
      assert snapshot(w) == before
    end

    test "WF56 the same request answers the same and writes one entry" do
      %{w: w, started: s} = behind(two_phases(%{person: "pedro"}), two_phases(%{person: "lead2"}))
      cmd = %{request_id: req(), id: s.case_id}

      {:ok, first} = upgrade(w, "marta", cmd)
      before = snapshot(w)
      {:ok, second} = upgrade(w, "marta", cmd)

      assert first == second
      assert snapshot(w) == before
      assert [:upgraded] = for(%{kind: :upgraded = k} <- stored(w, s.case_id).history, do: k)
      assert sent_to(w, s.work_id) == ["lead2", "pedro"]
    end

    test "WF56 a handoff that failed goes out once when the call is repeated" do
      %{w: w, started: s} = behind(two_phases(%{person: "pedro"}), two_phases(%{person: "lead2"}))
      cmd = %{request_id: req(), id: s.case_id}
      full = %{w.d.config | handoff_per_hour: 0}

      {:ok, first} = upgrade(%{w | d: %{w.d | config: full}}, "marta", cmd)
      assert [%{to: "lead2", status: {:failed, :rate_limited}}] = first.handoffs

      {:ok, second} = upgrade(w, "marta", cmd)
      {:ok, third} = upgrade(w, "marta", cmd)
      assert [%{to: "lead2", status: :sent}] = second.handoffs
      assert second == third
      assert sent_to(w, s.work_id) == ["lead2", "pedro"]
    end

    for {title, from, to, assignees, role} <- [
          {"person to person", %{person: "pedro"}, %{person: "lead2"}, ["lead2"], nil},
          {"person to role", %{person: "pedro"}, %{role: "role:lead"}, [], "role:lead"},
          {"role to person", %{role: "role:lead"}, %{person: "ana"}, ["ana"], nil},
          {"agent of a person to another person", %{agent_of: "pedro"}, %{person: "ana"}, ["ana"],
           nil}
        ] do
      test "WF58 an open work nobody took goes #{title}, with one handoff" do
        {from, to} = unquote(Macro.escape({from, to}))
        %{w: w, started: s} = behind(two_phases(from), two_phases(to))
        before = work_of(w, s.work_id)
        told = sent_to(w, s.work_id)
        cmd = %{request_id: req(), id: s.case_id}

        {:ok, result} = upgrade(w, "marta", cmd)
        {:ok, ^result} = upgrade(w, "marta", cmd)

        work = work_of(w, s.work_id)
        assert Enum.map(work.assignees, & &1.id) == unquote(assignees)
        assert work.role == unquote(role)
        assert work.state == :open
        assert work.title == before.title
        assert work.acceptance == before.acceptance

        [new] = unquote(assignees) ++ List.wrap(unquote(role))
        assert [%{to: ^new, status: :sent}] = result.handoffs
        assert result.handed_to == new
        assert sent_to(w, s.work_id) == Enum.sort([new | told])
      end
    end

    test "WF58 the same person as another kind of responsible moves nothing" do
      %{w: w, started: s} =
        behind(two_phases(%{person: "pedro"}), two_phases(%{agent_of: "pedro"}))

      before = work_of(w, s.work_id)
      result = upgrade!(w, "marta", %{id: s.case_id})

      assert result.handoffs == []
      refute result[:handed_to]
      assert work_of(w, s.work_id) == before
    end

    defp kept(w, s, v2) do
      before = work_of(w, s.work_id)
      told = sent_to(w, s.work_id)
      result = upgrade!(w, "marta", %{id: s.case_id})

      assert %{status: :upgraded, handoffs: []} = result
      after_ = work_of(w, s.work_id)

      for field <- ~w(assignees role title description acceptance expected_time expected_at
                      claim state history)a,
          do: assert(Map.fetch!(after_, field) == Map.fetch!(before, field))

      assert stored(w, s.case_id).version_id == v2
      assert sent_to(w, s.work_id) == told
    end

    defp held(draft) do
      v1 = two_phases(draft, %{expected_time: "P2D"})
      v2 = two_phases(%{person: "lead2"}, %{expected_time: "P9D", work_title: "New {case}"})
      behind(v1, v2)
    end

    test "WF57 a work taken keeps its people, text and expected time" do
      %{w: w, started: s, v2: v2} = held(%{person: "pedro"})
      {:ok, _} = take(w, "pedro", s.work_id)
      kept(w, s, v2)
    end

    test "WF57 a role work taken keeps them" do
      %{w: w, started: s, v2: v2} = held(%{role: "role:lead"})
      {:ok, _} = take(w, "lead", s.work_id)
      kept(w, s, v2)
    end

    test "WF57 a blocked work keeps them" do
      %{w: w, started: s, v2: v2} = held(%{person: "pedro"})
      {:ok, _} = take(w, "pedro", s.work_id)
      update!(w, "pedro", %{id: s.work_id, state: :blocked, reason: "No data."})
      kept(w, s, v2)
    end

    test "WF57 a work reassigned by hand keeps them" do
      %{w: w, started: s, v2: v2} = held(%{person: "pedro"})
      update!(w, "marta", %{id: s.work_id, unassign: ["pedro"], assign: ["ana"]})
      kept(w, s, v2)
    end

    test "WF57 a role work given to a person by hand keeps them" do
      %{w: w, started: s, v2: v2} = held(%{role: "role:lead"})
      update!(w, "marta", %{id: s.work_id, assign: ["lead"]})
      kept(w, s, v2)
    end
  end

  describe "a work put back to open" do
    test "WF58 nobody has it now, so it goes to the new responsible" do
      %{w: w, started: s} = behind(two_phases(%{person: "pedro"}), two_phases(%{person: "lead2"}))
      {:ok, _} = take(w, "pedro", s.work_id)
      update!(w, "pedro", %{id: s.work_id, state: :open})

      assert %{handed_to: "lead2"} = upgrade!(w, "marta", %{id: s.case_id})
      assert [%{id: "lead2"}] = work_of(w, s.work_id).assignees
    end
  end

  describe "a phase that changed" do
    defp renamed(v1_extra \\ %{}) do
      v1 = two_phases(%{person: "pedro"}, v1_extra)

      v2 = [
        phase("Write", %{person: "pedro"}, %{next: "Send"}),
        phase("Send", %{person: "ana"})
      ]

      behind(v1, v2)
    end

    test "WF59 a renamed phase is refused without phase and writes nothing" do
      %{w: w, started: s} = renamed()
      before = snapshot(w)

      assert {:error, %{code: :phase_gone}} = upgrade(w, "marta", %{id: s.case_id})
      assert snapshot(w) == before
    end

    test "WF59 upgraded with phase, its open work takes the name, closes and advances" do
      %{w: w, started: s} = renamed()

      assert %{phase: "Write", phase_from: "Draft"} =
               upgrade!(w, "marta", %{id: s.case_id, phase: "Write"})

      assert %{phase: "Write", visit: 1} = work_of(w, s.work_id)
      assert %{phase: "Write", steps: [%{phase: "Write"} = step]} = case!(w, "marta", s.case_id)
      refute Map.has_key?(step, :was)
      assert work!(w, "pedro", s.work_id).case.phase == "Write"

      assert %{case: %{phase: "Send", next_work_id: _}} = close!(w, "pedro", s.work_id)
    end

    test "WF59 phase is refused while the name exists, or for a phase the version lacks" do
      %{w: w, started: s} = renamed()
      before = snapshot(w)

      assert {:error, %{code: :invalid_input}} =
               upgrade(w, "marta", %{id: s.case_id, phase: "Other"})

      assert snapshot(w) == before

      %{w: w, started: s} =
        behind(two_phases(%{person: "pedro"}), two_phases(%{person: "lead2"}))

      assert {:error, %{code: :invalid_input}} =
               upgrade(w, "marta", %{id: s.case_id, phase: "Send"})

      assert stored(w, s.case_id).version == 1
    end

    test "WF59 a stuck case resumed after the rename does not repeat a visit" do
      %{w: w, started: s} = renamed()
      close!(w, "pedro", s.work_id, %{outcome: :rejected})
      upgrade!(w, "marta", %{id: s.case_id, phase: "Write"})

      {:ok, %{work_id: resumed}} =
        Resume.run(w.d, "marta", %{request_id: req(), id: s.case_id}, key("marta"))

      assert %{phase: "Write", visit: 2} = work_of(w, resumed)
    end

    test "WF60 a responsible who is not available refuses the case and writes nothing" do
      %{w: w, started: s} = behind(two_phases(%{person: "pedro"}), two_phases(%{person: "lead2"}))
      leaves(w, "lead2")
      before = snapshot(w)

      assert {:error, %{code: :responsible_unavailable, message: message}} =
               upgrade(w, "marta", %{id: s.case_id})

      assert message =~ "Draft"
      assert snapshot(w) == before
    end

    test "WF56 a stalled case already on the approved version names the stalled phase" do
      w = world()
      workflow!(w, two_phases(%{person: "pedro"}))
      s = start!(w)
      ana = member(w, "ana")
      leaves(w, "ana")
      close!(w, "pedro", s.work_id)
      returns(w, ana)

      assert %{phase: "Draft", stalled: %{phase: "Send"}} = stored(w, s.case_id)
      assert %{status: :already_current, phase: "Send"} = upgrade!(w, "marta", %{id: s.case_id})
    end

    test "WF61 a stalled case is upgraded, stays stuck and resumes for the new person" do
      w = world()

      v = fn review ->
        [
          phase("Draft", %{person: "pedro"}, %{next: "Review"}),
          phase("Review", %{person: review})
        ]
      end

      wf = workflow!(w, v.("lead2"))
      s = start!(w)
      gone = member(w, "lead2")
      leaves(w, "lead2")
      close!(w, "pedro", s.work_id)
      assert %{phase: "Review"} = stored(w, s.case_id).stalled
      returns(w, gone)
      revise!(w, wf, v.("ana"))
      leaves(w, "lead2")

      assert %{status: :upgraded, phase: "Review", handoffs: []} =
               result = upgrade!(w, "marta", %{id: s.case_id})

      refute result[:work_id]
      assert %{stalled: %{phase: "Review"}} = stored(w, s.case_id)
      assert length(works(w)) == 1

      {:ok, %{work_id: work_id, handoffs: [%{to: "ana"}]}} =
        Resume.run(w.d, "marta", %{request_id: req(), id: s.case_id}, key("marta"))

      assert [%{id: "ana"}] = work_of(w, work_id).assignees
    end

    test "WF56 a done or cancelled case is refused" do
      %{w: w, wf: wf, started: s} =
        behind(two_phases(%{person: "pedro"}), two_phases(%{person: "lead2"}))

      {:ok, _} = Cancel.run(w.d, "marta", %{request_id: req(), id: s.case_id, reason: "No."})
      done = start!(w, "Done")
      %{case: %{next_work_id: send}} = close!(w, "lead2", done.work_id)
      close!(w, "ana", send)
      revise!(w, wf, two_phases(%{person: "pedro"}))
      before = snapshot(w)

      for id <- [s.case_id, done.case_id],
          do: assert({:error, %{code: :invalid_transition}} = upgrade(w, "marta", %{id: id}))

      assert %{cases: [], left: 0} = upgrade!(w, "marta", %{workflow_id: wf.workflow_id})
      assert snapshot(w) == before
    end
  end

  describe "who upgrades" do
    test "WF62 only who decides in the area; not the starter" do
      w = world()
      wf = workflow!(w, two_phases(%{person: "pedro"}))
      {:ok, s} = Start.run(w.d, "pedro", %{request_id: req(), area: "projects", name: "Acme"})
      revise!(w, wf, two_phases(%{person: "lead2"}))
      before = snapshot(w)

      for cmd <- [%{id: s.case_id}, %{workflow_id: wf.workflow_id}], dry <- [true, false] do
        assert {:error, %{code: :forbidden}} =
                 upgrade(w, "pedro", Map.put(cmd, :dry_run, dry))
      end

      assert snapshot(w) == before
    end

    test "WF62 who does not see the area gets the answer of one that does not exist" do
      w = world()

      {:ok, created} =
        Propose.run(w.d, "marta", %{
          request_id: req(),
          area: "secret",
          name: "Hidden",
          phases: two_phases(%{person: "marta"})
        })

      approve!(w, created.version_id)
      {:ok, s} = Start.run(w.d, "marta", %{request_id: req(), area: "secret", name: "Bonus"})

      for {field, hidden, missing} <- [
            {:id, s.case_id, "case_999"},
            {:workflow_id, created.workflow_id, "workflow_999"}
          ] do
        assert {:error, %{code: :not_found, message: a}} =
                 upgrade(w, "pedro", %{field => hidden})

        assert {:error, %{code: :not_found, message: b}} =
                 upgrade(w, "pedro", %{field => missing})

        assert String.replace(a, hidden, "x") == String.replace(b, missing, "x")
      end
    end

    test "WF62 a workflow waiting for its first approval does not exist for who does not see it" do
      w = world()

      {:ok, pending} =
        Propose.run(w.d, "pedro", %{
          request_id: req(),
          area: "projects",
          name: "Draft",
          phases: two_phases(%{person: "pedro"})
        })

      assert {:error, %{code: :not_found}} =
               upgrade(w, "ana", %{workflow_id: pending.workflow_id})

      assert {:error, %{code: :invalid_transition}} =
               upgrade(w, "marta", %{workflow_id: pending.workflow_id})
    end

    test "WF62 one of id or workflowId, and phase only with id" do
      %{w: w, wf: wf, started: s} =
        behind(two_phases(%{person: "pedro"}), two_phases(%{person: "lead2"}))

      for cmd <- [
            %{},
            %{id: s.case_id, workflow_id: wf.workflow_id},
            %{workflow_id: wf.workflow_id, phase: "Draft"}
          ],
          do: assert({:error, %{code: :invalid_input}} = upgrade(w, "marta", cmd))
    end

    test "WF56 the cases of an archived workflow move to its last approved version" do
      %{w: w, wf: wf, started: s} =
        behind(two_phases(%{person: "pedro"}), two_phases(%{person: "lead2"}))

      {:ok, _} =
        Archive.run(w.d, "marta", %{request_id: req(), id: wf.workflow_id, reason: "Old."})

      assert %{status: :upgraded, version: 2} = upgrade!(w, "marta", %{id: s.case_id})
    end
  end

  describe "all the cases of a workflow" do
    # three cases on version 1: one can move, one cannot, one is already on 2
    defp three do
      w = world()
      wf = workflow!(w, two_phases(%{person: "pedro"}))
      first = start!(w, "One")
      second = start!(w, "Two")
      {:ok, _} = take(w, "pedro", second.work_id)
      revise!(w, wf, two_phases(%{person: "lead2"}))
      third = start!(w, "Three")
      leaves(w, "lead2")
      %{w: w, wf: wf, first: first, second: second, third: third}
    end

    test "WF63 one refused does not stop the others, and the answer says why" do
      %{w: w, wf: wf, first: a, second: b, third: c} = three()

      result = upgrade!(w, "marta", %{workflow_id: wf.workflow_id})

      assert result.left == 0
      assert [one, two, three] = result.cases
      assert %{status: :refused, error: %{code: :responsible_unavailable}} = one
      assert one.case_id == a.case_id
      assert %{status: :upgraded} = two
      assert two.case_id == b.case_id
      assert %{status: :already_current} = three
      assert three.case_id == c.case_id
      assert stored(w, a.case_id).version == 1
      assert stored(w, b.case_id).version == 2
    end

    test "WF63 a repeated call after a partial failure upgrades each case once" do
      w = world()
      wf = workflow!(w, two_phases(%{person: "pedro"}))
      cases = for n <- 1..3, do: start!(w, "Case #{n}")
      revise!(w, wf, two_phases(%{person: "lead2"}))
      cmd = %{request_id: req(), workflow_id: wf.workflow_id}

      # the lock of the plan and of the first case go through, the second case fails
      broken = %{w | d: %{w.d | uow: FailingUow}}
      Process.put(FailingUow, 3)
      assert_raise RuntimeError, "boom", fn -> upgrade(broken, "marta", cmd) end
      assert Enum.map(cases, &stored(w, &1.case_id).version) == [2, 1, 1]

      {:ok, result} = upgrade(w, "marta", cmd)
      {:ok, again} = upgrade(w, "marta", cmd)

      assert Enum.map(result.cases, & &1.status) == [:upgraded, :upgraded, :upgraded]
      assert again == result

      for s <- cases do
        assert [_] = for(%{kind: :upgraded} = e <- stored(w, s.case_id).history, do: e)
        assert sent_to(w, s.work_id) == ["lead2", "pedro"]
      end
    end

    test "WF63 a call takes 100, oldest first, and says how many are left" do
      w = world()
      wf = workflow!(w, [phase("Only", %{person: "pedro"})])
      cases = for n <- 1..103, do: start!(w, "Case #{n}")
      revise!(w, wf, [phase("Only", %{person: "pedro"})])

      preview = upgrade!(w, "marta", %{workflow_id: wf.workflow_id, dry_run: true})
      assert preview.left == 3

      result = upgrade!(w, "marta", %{workflow_id: wf.workflow_id})
      assert result.left == 3
      assert Enum.map(result.cases, & &1.case_id) == Enum.map(Enum.take(cases, 100), & &1.case_id)

      rest = upgrade!(w, "marta", %{workflow_id: wf.workflow_id})
      assert rest.left == 0
      # the three behind first: what is already current never keeps them out
      assert Enum.map(Enum.take(rest.cases, 3), & &1.status) == [:upgraded, :upgraded, :upgraded]
      assert length(rest.cases) == 100
    end

    test "WF64 dryRun writes and sends nothing, and leaves the requestId for the real run" do
      %{w: w, wf: wf} = three()
      cmd = %{request_id: req(), workflow_id: wf.workflow_id}
      before = snapshot(w)

      {:ok, preview} = upgrade(w, "marta", Map.put(cmd, :dry_run, true))
      assert preview.dry_run
      assert snapshot(w) == before

      {:ok, real} = upgrade(w, "marta", cmd)
      refute real[:dry_run]
      assert Enum.any?(real.cases, &(&1.status == :upgraded))

      assert Map.delete(preview, :dry_run) ==
               Map.update!(real, :cases, fn cases ->
                 Enum.map(cases, &Map.delete(&1, :handoffs))
               end)
    end

    test "WF64 dryRun of one case answers as the real run, refusals included" do
      %{w: w, started: s} = behind(two_phases(%{person: "pedro"}), two_phases(%{person: "lead2"}))
      cmd = %{request_id: req(), id: s.case_id}

      {:ok, preview} = upgrade(w, "marta", Map.put(cmd, :dry_run, true))
      {:ok, real} = upgrade(w, "marta", cmd)
      assert Map.delete(preview, :dry_run) == Map.delete(real, :handoffs)

      %{w: w, started: s} = renamed()

      assert {:error, %{code: :phase_gone}} =
               upgrade(w, "marta", %{id: s.case_id, dry_run: true})
    end
  end

  describe "a group call repeated after it stopped half way" do
    # three cases on version 1; the call moves the first and fails on the second
    defp half_done do
      w = world()
      wf = workflow!(w, two_phases(%{person: "pedro"}))
      cases = for n <- 1..3, do: start!(w, "Case #{n}")
      revise!(w, wf, two_phases(%{person: "lead2"}))
      cmd = %{request_id: req(), workflow_id: wf.workflow_id}

      broken = %{w | d: %{w.d | uow: FailingUow}}
      Process.put(FailingUow, 3)
      assert_raise RuntimeError, "boom", fn -> upgrade(broken, "marta", cmd) end
      Process.delete(FailingUow)
      assert Enum.map(cases, &stored(w, &1.case_id).version) == [2, 1, 1]

      %{w: w, wf: wf, cases: cases, cmd: cmd}
    end

    defp refused_writing_nothing(w, who, cmd, code) do
      before = snapshot(w)
      assert {:error, %{code: ^code}} = upgrade(w, who, cmd)
      assert snapshot(w) == before
    end

    test "WF62 a member who does not decide does not finish it" do
      %{w: w, cmd: cmd} = half_done()
      refused_writing_nothing(w, "pedro", cmd, :forbidden)
    end

    test "WF62 an owner who lost the right does not finish it" do
      %{w: w, cmd: cmd} = half_done()
      marta = member(w, "marta")
      returns(w, %{marta | roles: marta.roles -- ["role:partner"]})
      refused_writing_nothing(w, "marta", cmd, :forbidden)
    end

    test "WF62 a suspended network and a retiring area do not finish it" do
      %{w: w, cmd: cmd} = half_done()
      Tejente.Knowledge.Test.InMemory.NetworkStatus.record(w.d.scope, :suspended)
      refused_writing_nothing(w, "marta", cmd, :network_suspended)

      Tejente.Knowledge.Test.InMemory.NetworkStatus.record(w.d.scope, :active)
      Env.update_net(w.d.scope, fn net -> put_in(net.areas["projects"].status, :retiring) end)
      refused_writing_nothing(w, "marta", cmd, :area_retiring)
    end

    test "WF63 the requestId of one workflow is not taken for another" do
      %{w: w, cmd: cmd} = half_done()
      refused_writing_nothing(w, "marta", %{cmd | workflow_id: "workflow_other"}, :invalid_input)
    end

    test "WF62 who does not see the area gets the answer of a missing workflow" do
      w = world()

      {:ok, wf} =
        Propose.run(w.d, "marta", %{
          request_id: req(),
          area: "secret",
          name: "Hidden",
          phases: [phase("Only", %{person: "marta"})]
        })

      approve!(w, wf.version_id)
      cmd = %{request_id: req(), workflow_id: wf.workflow_id}
      upgrade!(w, "marta", cmd)

      assert {:error, %{code: :not_found, message: message}} = upgrade(w, "pedro", cmd)
      assert message == "Workflow #{wf.workflow_id} not found"
    end

    test "WF63 who decides finishes it, with one handoff each" do
      %{w: w, cases: cases, cmd: cmd} = half_done()

      {:ok, result} = upgrade(w, "marta", cmd)

      assert Enum.map(result.cases, & &1.status) == [:upgraded, :upgraded, :upgraded]
      for s <- cases, do: assert(sent_to(w, s.work_id) == ["lead2", "pedro"])
    end
  end

  describe "who is behind" do
    test "WF66 approving a version says how many open cases follow an earlier one" do
      w = world()
      wf = workflow!(w, two_phases(%{person: "pedro"}))
      start!(w, "One")
      two = start!(w, "Two")
      {:ok, _} = Cancel.run(w.d, "marta", %{request_id: req(), id: two.case_id, reason: "No."})
      start!(w, "Three")

      {:ok, revised} =
        Revise.run(w.d, "pedro", %{
          request_id: req(),
          id: wf.workflow_id,
          phases: two_phases(%{person: "lead2"})
        })

      assert %{effects: [approved, behind]} = approve!(w, revised.version_id)
      assert approved =~ "approved (version 2"
      assert behind =~ "2 open cases"
      assert behind =~ "case-upgrade"
    end

    test "WF66 with no case behind, approving says nothing more" do
      w = world()

      {:ok, created} =
        Propose.run(w.d, "pedro", %{
          request_id: req(),
          area: "projects",
          name: "Proposals",
          phases: two_phases(%{person: "pedro"})
        })

      assert %{effects: [_]} = approve!(w, created.version_id)
    end

    defp seen_behind(w, case_id) do
      {:ok, %{cases: cases}} = Search.run(w.d, "marta", %{})
      {:ok, %{workflows: [counts]}} = Status.run(w.d, "marta", %{})

      {case!(w, "marta", case_id)[:behind], Enum.find(cases, &(&1.id == case_id))[:behind],
       counts.behind}
    end

    test "WF67 case-get, case-search and status say it, until the case is upgraded" do
      w = world()
      wf = workflow!(w, two_phases(%{person: "pedro"}))
      s = start!(w)
      assert seen_behind(w, s.case_id) == {nil, nil, 0}

      revise!(w, wf, two_phases(%{person: "lead2"}))
      assert seen_behind(w, s.case_id) == {true, true, 1}

      upgrade!(w, "marta", %{id: s.case_id})
      assert seen_behind(w, s.case_id) == {nil, nil, 0}
    end

    test "WF67 a finished case is never behind" do
      w = world()
      wf = workflow!(w, two_phases(%{person: "pedro"}))
      s = start!(w)
      {:ok, _} = Cancel.run(w.d, "marta", %{request_id: req(), id: s.case_id, reason: "No."})
      revise!(w, wf, two_phases(%{person: "lead2"}))

      assert seen_behind(w, s.case_id) == {nil, nil, 0}
    end

    test "WF67 case-search reads the versions once, for 2 cases as for 20" do
      counted = fn n ->
        w = world()
        wf = workflow!(w, two_phases(%{person: "pedro"}))
        for i <- 1..n, do: start!(w, "Case #{i}")
        revise!(w, wf, two_phases(%{person: "lead2"}))
        Process.put(CountingWorkflows, 0)

        {:ok, %{cases: cases}} =
          Search.run(%{w.d | workflows: CountingWorkflows}, "marta", %{limit: 100})

        assert length(cases) == n
        assert Enum.all?(cases, & &1.behind)
        Process.get(CountingWorkflows)
      end

      assert counted.(2) == counted.(20)
      assert counted.(20) == 1
    end
  end
end
