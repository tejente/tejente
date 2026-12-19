defmodule Tejente.Knowledge.WorkOverdueTest do
  @moduledoc "WK11 (request 17): events and notices of work, and what happens when it is late."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Work.Application.{Close, Create, NotifyOverdue, Update}

  defp world, do: Tejente.Knowledge.Test.Fixture.setup()

  defp create(w, actor, fields) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "projects", title: "Entregar el informe"},
        Map.new(fields)
      )

    {:ok, %{work_id: id}} = Create.run(w.d, actor, cmd)
    id
  end

  defp summaries(w, who),
    do: w |> delivered(who) |> Enum.flat_map(fn n -> Enum.map(n.notice.items, & &1.summary) end)

  describe "late work" do
    test "WK11 an open work past its due date tells its assignees and the owner of the area, once" do
      w = world()
      id = create(w, "pedro", %{assignees: ["ana"], due_at: "2026-12-12T10:00:00Z"})
      _on_time = create(w, "pedro", %{title: "Con tiempo", due_at: "2027-06-01T10:00:00Z"})
      _no_date = create(w, "pedro", %{title: "Sin fecha"})

      # the clock starts at 2026-12-10: nothing is late yet
      assert {:ok, %{notified: []}} = NotifyOverdue.run(w.d)

      Clock.advance_days(w.env, 3)
      assert {:ok, %{notified: [^id]}} = NotifyOverdue.run(w.d)

      assert Enum.any?(summaries(w, "ana"), &(&1 =~ "Trabajo vencido" and &1 =~ id))
      assert Enum.any?(summaries(w, "role:partner"), &(&1 =~ "Trabajo vencido" and &1 =~ id))

      # once: the next sweep says nothing more
      assert {:ok, %{notified: []}} = NotifyOverdue.run(w.d)
    end

    test "WK11 a closed work is never late, and a new due date lets a work be late again" do
      w = world()
      done = create(w, "pedro", %{due_at: "2026-12-11T10:00:00Z"})
      late = create(w, "pedro", %{title: "Tarde", due_at: "2026-12-11T10:00:00Z"})

      {:ok, _} =
        Close.run(w.d, "pedro", %{
          request_id: req(),
          id: done,
          outcome: :done,
          reason: "Hecho a tiempo"
        })

      Clock.advance_days(w.env, 2)
      assert {:ok, %{notified: [^late]}} = NotifyOverdue.run(w.d)

      {:ok, _} =
        Update.run(w.d, "pedro", %{request_id: req(), id: late, due_at: "2026-12-14T10:00:00Z"})

      assert {:ok, %{notified: []}} = NotifyOverdue.run(w.d)

      Clock.advance_days(w.env, 3)
      assert {:ok, %{notified: [^late]}} = NotifyOverdue.run(w.d)
    end

    test "WK11 the work says it was told, and the event is in the feed of the network" do
      w = world()
      id = create(w, "pedro", %{due_at: "2026-12-11T10:00:00Z"})
      Clock.advance_days(w.env, 2)
      {:ok, _} = NotifyOverdue.run(w.d)

      assert %{overdue_notified_at: %DateTime{}} = w.d.work.get(w.d.scope, id)

      types = w.d.events.read_after(w.d.scope, 0, 500) |> Enum.map(& &1.event.type)
      assert "WorkCreated" in types and "WorkOverdue" in types
    end
  end

  describe "closing tells who asked" do
    test "WK11 the author hears it was closed by somebody else, and not when they closed it themselves" do
      w = world()
      mine = create(w, "pedro", %{assignees: ["ana"]})
      theirs = create(w, "pedro", %{title: "Otro", assignees: ["ana"]})

      {:ok, _} =
        Close.run(w.d, "ana", %{request_id: req(), id: mine, outcome: :done, reason: "Lo hice yo"})

      {:ok, _} =
        Close.run(w.d, "pedro", %{
          request_id: req(),
          id: theirs,
          outcome: :obsolete,
          reason: "Ya no hace falta"
        })

      told = summaries(w, "pedro")
      assert Enum.any?(told, &(&1 =~ "Trabajo cerrado (done)" and &1 =~ mine))
      refute Enum.any?(told, &(&1 =~ theirs))
    end
  end
end
