defmodule Tejente.Knowledge.CaseUpgradeTest do
  @moduledoc "WF55–WF64 (ADR-131): an open case moves to the approved version of its workflow."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.{Get, Start}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.{Propose, Revise}

  @extra [
    %{id: "lead", kind: :person, roles: ["role:lead", "role:employee"]},
    %{id: "lead2", kind: :person, roles: ["role:lead", "role:employee"]},
    %{id: "clerk", kind: :person, roles: ["role:clerk", "role:employee"]}
  ]

  defp world, do: Fixture.setup(actors: Fixture.actors() ++ @extra)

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

    test "WF55 case-get shows the step of the gone phase", %{w: w, started: s} do
      assert [%{phase: "Draft", state: :done}, %{phase: "Send"}] =
               case!(w, "marta", s.case_id).steps
    end
  end
end
