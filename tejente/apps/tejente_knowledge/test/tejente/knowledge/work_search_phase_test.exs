defmodule Tejente.Knowledge.WorkSearchPhaseTest do
  @moduledoc "WK23 (ADR-088): `work search` by the phase of a case."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.Start
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Work.Application.{Create, Search}
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Application.Propose

  defp world do
    w = Fixture.setup()

    for area <- ~w(projects building-solutions) do
      {:ok, created} =
        Propose.run(w.d, "pedro", %{
          request_id: req(),
          area: area,
          name: "Flow",
          phases: [
            %{
              name: "Planificación",
              responsible: %{person: "pedro"},
              closes: "c",
              work_title: "Plan {case}"
            }
          ]
        })

      {:ok, %{results: [%{ok: true}]}} =
        Decide.run(w.d, owner(w, area), %{
          request_id: req(),
          ids: [created.version_id],
          action: :approve
        })
    end

    w
  end

  defp owner(_w, "projects"), do: "marta"
  defp owner(_w, _area), do: "ana"

  defp start!(w, area, name) do
    {:ok, started} = Start.run(w.d, "pedro", %{request_id: req(), area: area, name: name})
    Clock.advance_days(w.env, 1)
    started.work_id
  end

  defp by_hand(w) do
    {:ok, %{work_id: id}} =
      Create.run(w.d, "pedro", %{request_id: req(), area: "projects", title: "Planificación"})

    id
  end

  defp search(w, cmd) do
    {:ok, result} = Search.run(w.d, "pedro", cmd)
    result
  end

  defp ids(result), do: Enum.map(result.works, & &1.id)

  test "WK23 two phase names are compared whole, ignoring case and accents" do
    assert Work.same_phase?("Planificación", "planificacion")
    assert Work.same_phase?("Code Review", "  CODE   review ")
    refute Work.same_phase?("Planificación", "plan")
    refute Work.same_phase?("Code Review", "Review")
    refute Work.same_phase?(nil, "plan")
    refute Work.same_phase?("Plan", "")
  end

  test "WK23 lists only the works of the phase, never one created by hand" do
    w = world()
    first = start!(w, "projects", "Acme")
    by_hand(w)

    for phase <- ["Planificación", "planificacion", "PLANIFICACIÓN"] do
      result = search(w, %{phase: phase})
      assert ids(result) == [first]
      assert result.total == 1
    end

    assert %{total: 0, works: []} = search(w, %{phase: "Implementación"})
    assert %{total: 0, works: []} = search(w, %{phase: "Plan"})
    assert %{total: 2} = search(w, %{})
  end

  test "WK23 combines with areas, and total and the cursor follow the filter" do
    w = world()
    a = start!(w, "projects", "A")
    by_hand(w)
    b = start!(w, "building-solutions", "B")
    c = start!(w, "projects", "C")

    assert %{total: 3} = search(w, %{phase: "planificacion"})

    assert ids(search(w, %{phase: "planificacion", areas: ["building-solutions"]})) == [b]

    first = search(w, %{phase: "planificacion", areas: ["projects"], limit: 1})
    assert first.total == 2
    assert ids(first) == [c]

    second =
      search(w, %{
        phase: "planificacion",
        areas: ["projects"],
        limit: 1,
        cursor: first.next_cursor
      })

    assert ids(second) == [a]
    refute second.next_cursor
  end
end
