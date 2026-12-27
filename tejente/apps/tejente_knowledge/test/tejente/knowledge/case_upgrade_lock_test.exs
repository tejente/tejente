defmodule Tejente.Knowledge.CaseUpgradeLockTest do
  @moduledoc """
  WF55 (ADR-131): a close or a block checked before the version of its case changes and saved after it asks
  for the approval again under the lock of the area. In PostgreSQL, with the change made between the reads
  and the lock.
  """
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Cases.Application.Start
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Work.Application.{Close, Update}
  alias Tejente.Knowledge.Workflows.Application.{Propose, Revise}

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    :ok
  end

  # Runs the hook once, after the reads of the caller and before it takes its lock.
  defmodule HookUow do
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.UnitOfWork

    @impl true
    def in_area(scope, area, work), do: in_areas(scope, [area], work)

    @impl true
    def in_areas(scope, areas, work) do
      if hook = Process.delete(__MODULE__), do: hook.()
      EctoUnitOfWork.in_areas(scope, areas, work)
    end
  end

  defp phases(draft) do
    [
      Map.merge(
        %{
          name: "Draft",
          responsible: %{person: "pedro"},
          closes: "c",
          work_title: "Draft",
          blocked_exit: "Send",
          next: "Send"
        },
        draft
      ),
      %{name: "Send", responsible: %{person: "pedro"}, closes: "c", work_title: "Send"}
    ]
  end

  defp key(id), do: %{key: id, key_id: id, available: [id]}
  defp req, do: "r-#{System.unique_integer([:positive])}"

  defp approve!(w, id) do
    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [id], action: :approve})
  end

  # a case on version 1, whose Draft needs no approval, and version 2, approved, where it does
  defp world do
    w = Postgres.world()

    {:ok, created} =
      Propose.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "Proposals",
        phases: phases(%{})
      })

    approve!(w, created.version_id)

    {:ok, started} =
      Start.run(w.d, "marta", %{request_id: req(), area: "projects", name: "Acme"})

    {:ok, revised} =
      Revise.run(w.d, "pedro", %{
        request_id: req(),
        id: created.workflow_id,
        phases: phases(%{requires_approval: true})
      })

    approve!(w, revised.version_id)
    %{w: w, started: started, v2: revised.version_id}
  end

  # what an upgrade does to the case, between the reads of the caller and its lock
  defp move_case_before_lock(w, case_id, version_id) do
    Process.put(HookUow, fn ->
      EctoUnitOfWork.in_area(w.d.scope, "projects", fn tx ->
        c = w.d.cases.get(tx, case_id)
        :ok = w.d.cases.save(tx, %{c | version_id: version_id, version: 2})
      end)
    end)

    %{w | d: %{w.d | uow: HookUow}}
  end

  defp work(w, id), do: w.d.work.get(w.d.scope, id)
  defp stored(w, id), do: w.d.cases.get(w.d.scope, id)

  test "WF55 a close checked before the change cannot close without approval" do
    %{w: w, started: started, v2: v2} = world()
    before = work(w, started.work_id)
    steps = stored(w, started.case_id).steps
    hooked = move_case_before_lock(w, started.case_id, v2)

    cmd = %{request_id: req(), id: started.work_id, outcome: :done, reason: "Ready."}

    assert {:error, %{code: :approval_required}} =
             Close.run(hooked.d, "pedro", cmd, key("pedro"))

    assert work(w, started.work_id) == before
    assert stored(w, started.case_id).steps == steps
    assert length(w.d.work.list(w.d.scope, %{})) == 1
  end

  test "WF55 who may decide closes it, and the step says who approved" do
    %{w: w, started: started, v2: v2} = world()
    hooked = move_case_before_lock(w, started.case_id, v2)

    cmd = %{request_id: req(), id: started.work_id, outcome: :done, reason: "Ready."}

    assert {:ok, %{case: %{phase: "Send"}}} =
             Close.run(hooked.d, "pedro", cmd, Map.put(key("pedro"), :decide, true))

    assert [%{approved_by: "pedro"}, _] = stored(w, started.case_id).steps
  end

  test "WF55 a block checked before the change cannot leave by the exit without approval" do
    %{w: w, started: started, v2: v2} = world()

    {:ok, _} =
      Update.run(
        w.d,
        "pedro",
        %{request_id: req(), id: started.work_id, state: :in_progress},
        key("pedro")
      )

    before = work(w, started.work_id)
    steps = stored(w, started.case_id).steps
    hooked = move_case_before_lock(w, started.case_id, v2)

    cmd = %{request_id: req(), id: started.work_id, state: :blocked, reason: "No data."}

    assert {:error, %{code: :approval_required}} =
             Update.run(hooked.d, "pedro", cmd, key("pedro"))

    assert work(w, started.work_id) == before
    assert stored(w, started.case_id).steps == steps
    assert length(w.d.work.list(w.d.scope, %{})) == 1
  end
end
