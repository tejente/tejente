defmodule Tejente.Knowledge.NoticeQueueTest do
  # XN4, XN5 (SPRINT-149, ADR-142): what an event of a case leaves in the queue of each system.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.NoticesWorld

  alias Tejente.Knowledge.Cases.Application.{Cancel, Upgrade}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Work.Application.Create

  setup do
    w = Fixture.setup()
    system!(w, "extsys_a")
    system!(w, "extsys_b")
    w
  end

  defp queued(w, system),
    do: w.d.scope |> w.d.deliveries.recent(system, 100) |> Enum.reverse()

  defp events(w, system), do: Enum.map(queued(w, system), & &1.event)

  test "XN4 each system gets the events it asked for, once each, from case-start to the end", w do
    workflow!(w, %{
      notifies: [
        asks("extsys_a", ["case.started", "case.advanced", "case.finished"]),
        asks("extsys_b", [{"work.closed", ["planificacion"]}, {"case.advanced", ["analisis"]}])
      ]
    })

    %{work_id: analyse} = start!(w)
    plan = close!(w, analyse)
    build = close!(w, plan)
    close!(w, build)

    assert events(w, "extsys_a") ==
             ["case.started", "case.advanced", "case.advanced", "case.finished"]

    assert [%{event: "work.closed"} = closed] = queued(w, "extsys_b")
    assert closed.stream == "work:" <> plan
  end

  test "XN4 keeps ids and the name of the event, a number that grows within the case and no text",
       w do
    workflow!(w, %{
      notifies: [asks("extsys_a", ["case.started", "case.advanced", "work.created"])]
    })

    %{work_id: analyse, case_id: case_id} = start!(w, "Secret client name")
    close!(w, analyse, "A reason nobody else should keep")

    rows = queued(w, "extsys_a")
    assert Enum.map(rows, & &1.case_id) |> Enum.uniq() == [case_id]
    assert Enum.map(rows, & &1.area) |> Enum.uniq() == ["projects"]
    numbers = Enum.map(rows, & &1.number)
    assert numbers == Enum.sort(numbers) and numbers == Enum.uniq(numbers)
    assert Enum.all?(rows, &(&1.state == :waiting and &1.attempts == 0))
    assert Enum.all?(rows, &String.starts_with?(&1.id, "msg_"))

    text = inspect(rows, limit: :infinity)

    for part <- ["Secret client", "reason nobody", "analisis", "Analyse"],
        do: refute(text =~ part)
  end

  test "XN4 a blocked phase and a cancelled case are told", w do
    workflow!(w, %{
      notifies: [asks("extsys_a", ["case.blocked", "work.state_changed", "case.cancelled"])]
    })

    %{work_id: analyse, case_id: case_id} = start!(w)
    build = w |> close!(analyse) |> then(&close!(w, &1))
    update!(w, build, %{state: :in_progress})
    update!(w, build, %{state: :blocked, reason: "Waiting"})

    {:ok, _} =
      Cancel.run(w.d, "marta", %{request_id: Fixture.req(), id: case_id, reason: "No."})

    assert Enum.sort(events(w, "extsys_a")) ==
             Enum.sort(
               ~w(work.state_changed work.state_changed case.blocked) ++ ["case.cancelled"]
             )
  end

  test "XN4 an open case tells by its own version until case-upgrade", w do
    created = workflow!(w, %{notifies: [asks("extsys_a", ["case.advanced"])]})
    %{work_id: analyse, case_id: case_id} = start!(w)

    {:ok, next} =
      revise(w, created.workflow_id, %{notifies: [asks("extsys_b", ["case.advanced"])]})

    approve!(w, next.version_id)
    plan = close!(w, analyse)
    assert events(w, "extsys_a") == ["case.advanced"]
    assert events(w, "extsys_b") == []

    {:ok, %{status: :upgraded}} =
      Upgrade.run(w.d, "marta", %{request_id: Fixture.req(), id: case_id})

    close!(w, plan)
    assert events(w, "extsys_a") == ["case.advanced"]
    assert events(w, "extsys_b") == ["case.advanced"]
  end

  test "XN4 a work of no case, a system that is disabled and one with nothing confirmed queue nothing",
       w do
    workflow!(w, %{
      notifies: [
        asks("extsys_a", ["work.created", "case.started"]),
        asks("extsys_b", ["case.started"])
      ]
    })

    write(w.d, fn tx ->
      system = w.d.external_systems.get(tx, "extsys_b")
      w.d.external_systems.update(tx, %{system | disabled: true})
    end)

    {:ok, _} =
      Create.run(w.d, "marta", %{request_id: Fixture.req(), area: "projects", title: "Loose"})

    assert events(w, "extsys_a") == []
    start!(w)
    assert events(w, "extsys_a") == ["work.created", "case.started"]
    assert events(w, "extsys_b") == []
  end

  test "XN5 the case moves although the queue fails, and the log names ids only", w do
    workflow!(w, %{notifies: [asks("extsys_a", ["case.started", "case.advanced"])]})
    w = put_in(w.d.deliveries, __MODULE__.Failing)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        %{work_id: analyse} = start!(w, "Secret client name")
        assert is_binary(close!(w, analyse))
      end)

    assert log =~ "external notices not queued"
    refute log =~ "Secret client"
  end

  defmodule Failing do
    @moduledoc false
    alias Tejente.Knowledge.Test.InMemory.DeliveryStore

    defdelegate isolated(tx, about, fun), to: DeliveryStore
    def notifying(_tx, _source), do: raise("boom Secret client name")
  end
end
