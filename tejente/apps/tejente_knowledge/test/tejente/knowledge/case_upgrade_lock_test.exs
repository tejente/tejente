defmodule Tejente.Knowledge.CaseUpgradeLockTest do
  @moduledoc """
  WF55, WF63 (ADR-131), in PostgreSQL: a close or a block checked before its case is upgraded and saved after
  it asks for the approval again under the lock of the area, with the upgrade made between the reads and the
  lock; and upgrades and cancellations at once leave one history entry and a valid case.
  """
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Cases.Application.{Cancel, Start, Upgrade}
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
    %{w: w, started: started, workflow_id: created.workflow_id}
  end

  # the upgrade of another caller, between the reads of this one and its lock
  defp upgrade_before_lock(w, case_id) do
    Process.put(HookUow, fn ->
      {:ok, %{status: :upgraded}} =
        Upgrade.run(w.d, "marta", %{request_id: req(), id: case_id}, key("marta"))
    end)

    %{w | d: %{w.d | uow: HookUow}}
  end

  defp work(w, id), do: w.d.work.get(w.d.scope, id)
  defp stored(w, id), do: w.d.cases.get(w.d.scope, id)

  test "WF55 a close checked before the change cannot close without approval" do
    %{w: w, started: started} = world()
    before = work(w, started.work_id)
    steps = stored(w, started.case_id).steps
    hooked = upgrade_before_lock(w, started.case_id)

    cmd = %{request_id: req(), id: started.work_id, outcome: :done, reason: "Ready."}

    assert {:error, %{code: :approval_required}} =
             Close.run(hooked.d, "pedro", cmd, key("pedro"))

    assert work(w, started.work_id) == before
    assert stored(w, started.case_id).steps == steps
    assert length(w.d.work.list(w.d.scope, %{})) == 1
  end

  test "WF55 who may decide closes it, and the step says who approved" do
    %{w: w, started: started} = world()
    hooked = upgrade_before_lock(w, started.case_id)

    cmd = %{request_id: req(), id: started.work_id, outcome: :done, reason: "Ready."}

    assert {:ok, %{case: %{phase: "Send"}}} =
             Close.run(hooked.d, "pedro", cmd, Map.put(key("pedro"), :decide, true))

    assert [%{approved_by: "pedro"}, _] = stored(w, started.case_id).steps
  end

  test "WF55 a block checked before the change cannot leave by the exit without approval" do
    %{w: w, started: started} = world()

    {:ok, _} =
      Update.run(
        w.d,
        "pedro",
        %{request_id: req(), id: started.work_id, state: :in_progress},
        key("pedro")
      )

    before = work(w, started.work_id)
    steps = stored(w, started.case_id).steps
    hooked = upgrade_before_lock(w, started.case_id)

    cmd = %{request_id: req(), id: started.work_id, state: :blocked, reason: "No data."}

    assert {:error, %{code: :approval_required}} =
             Update.run(hooked.d, "pedro", cmd, key("pedro"))

    assert work(w, started.work_id) == before
    assert stored(w, started.case_id).steps == steps
    assert length(w.d.work.list(w.d.scope, %{})) == 1
  end

  defp upgraded(w, case_id),
    do: for(%{kind: :upgraded} = e <- stored(w, case_id).history, do: e)

  defp at_once(funs) do
    funs
    |> Task.async_stream(& &1.(), max_concurrency: length(funs), timeout: 30_000)
    |> Enum.map(fn {:ok, result} -> result end)
  end

  test "WF63 upgrades at once, of one case or of all, leave one history entry" do
    %{w: w, started: started, workflow_id: workflow_id} = world()

    one = fn ->
      Upgrade.run(w.d, "marta", %{request_id: req(), id: started.case_id}, key("marta"))
    end

    all = fn ->
      Upgrade.run(w.d, "marta", %{request_id: req(), workflow_id: workflow_id}, key("marta"))
    end

    results = at_once([one, one, all, all])

    assert Enum.all?(results, &match?({:ok, _}, &1))
    assert [_] = upgraded(w, started.case_id)
    assert %{state: :open, version: 2} = stored(w, started.case_id)
    assert length(w.d.work.list(w.d.scope, %{})) == 1
  end

  test "WF63 the same request at once, then repeated, answers the same" do
    %{w: w, workflow_id: workflow_id, started: started} = world()
    cmd = %{request_id: "same", workflow_id: workflow_id}
    run = fn -> Upgrade.run(w.d, "marta", cmd, key("marta")) end

    at_once([run, run])
    {:ok, first} = run.()
    {:ok, second} = run.()

    assert first == second
    assert [%{status: :upgraded, version: 2}] = first.cases
    assert [_] = upgraded(w, started.case_id)
  end

  test "WF63 an upgrade with a cancel leaves a valid case" do
    for _ <- 1..5 do
      Postgres.empty!()
      %{w: w, started: started} = world()

      [upgrade, cancel] =
        at_once([
          fn ->
            Upgrade.run(w.d, "marta", %{request_id: req(), id: started.case_id}, key("marta"))
          end,
          fn ->
            Cancel.run(w.d, "marta", %{request_id: req(), id: started.case_id, reason: "No."})
          end
        ])

      assert {:ok, %{state: :cancelled}} = cancel
      c = stored(w, started.case_id)
      assert c.state == :cancelled
      assert List.last(c.history).kind == :cancelled
      assert work(w, started.work_id).state == :obsolete

      case upgrade do
        {:ok, %{status: :upgraded}} -> assert [_] = upgraded(w, started.case_id)
        {:error, %{code: :invalid_transition}} -> assert [] = upgraded(w, started.case_id)
      end
    end
  end
end
