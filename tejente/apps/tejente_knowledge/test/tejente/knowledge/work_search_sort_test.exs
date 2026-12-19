defmodule Tejente.Knowledge.WorkSearchSortTest do
  @moduledoc "FT1, FT2, FT5, FT6 (redesign F4): sort by due date, overdue count and unassigned work."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Work.Application.{Close, Create, Search}

  # The clock of the world starts at 2026-12-10.
  defp world, do: Tejente.Knowledge.Test.Fixture.setup()

  defp create(w, actor, fields) do
    cmd = Map.merge(%{request_id: req(), area: "projects", title: "Trabajo"}, Map.new(fields))
    {:ok, %{work_id: id}} = Create.run(w.d, actor, cmd)
    # works created in the same instant would tie: one day apart, the first is the oldest
    Clock.advance_days(w.env, 1)
    id
  end

  defp search(w, actor, cmd \\ %{}) do
    {:ok, result} = Search.run(w.d, actor, cmd)
    result
  end

  defp titles(result), do: Enum.map(result.works, & &1.title)

  defp dated(w) do
    create(w, "pedro", title: "Sin fecha")
    create(w, "pedro", title: "Tarde", due_at: "2027-03-01T10:00:00Z")
    create(w, "pedro", title: "Pronto", due_at: "2026-12-12T10:00:00Z")
    create(w, "pedro", title: "Pronto bis", due_at: "2026-12-12T10:00:00Z")
  end

  test "FT5 without the new fields the answer is the one of today: newest first, no overdue" do
    w = world()
    dated(w)

    result = search(w, "pedro")
    assert titles(result) == ["Pronto bis", "Pronto", "Tarde", "Sin fecha"]
    refute Map.has_key?(result, :overdue)
  end

  test "FT1 sort due puts the earliest date first, ties by creation, and those without a date last" do
    w = world()
    dated(w)

    assert titles(search(w, "pedro", %{sort: :due})) == [
             "Pronto",
             "Pronto bis",
             "Tarde",
             "Sin fecha"
           ]
  end

  test "FT1 pages of the due order neither repeat nor skip, and have their own cursor" do
    w = world()
    dated(w)

    first = search(w, "pedro", %{sort: :due, limit: 2})
    assert titles(first) == ["Pronto", "Pronto bis"]

    create(w, "pedro", title: "Llega después", due_at: "2026-12-11T10:00:00Z")

    second = search(w, "pedro", %{sort: :due, limit: 2, cursor: first.next_cursor})
    assert titles(second) == ["Tarde", "Sin fecha"]

    assert {:error, %{code: :invalid_cursor}} =
             Search.run(w.d, "pedro", %{cursor: first.next_cursor})

    %{next_cursor: created} = search(w, "pedro", %{limit: 1})

    assert {:error, %{code: :invalid_cursor}} =
             Search.run(w.d, "pedro", %{sort: :due, cursor: created})

    assert {:error, %{code: :invalid_input}} = Search.run(w.d, "pedro", %{sort: :whenever})
  end

  test "FT2 with_overdue counts the standing works past their date among all that match, not the page" do
    w = world()
    late = create(w, "pedro", title: "Vencido 1", due_at: "2026-12-10T12:00:00Z")
    create(w, "pedro", title: "Vencido 2", due_at: "2026-12-10T13:00:00Z", assignees: ["ana"])
    create(w, "pedro", title: "A tiempo", due_at: "2027-06-01T10:00:00Z")
    create(w, "pedro", title: "Sin fecha")
    done = create(w, "pedro", title: "Hecho y vencido", due_at: "2026-12-10T14:00:00Z")
    Clock.advance_days(w.env, 2)

    {:ok, _} =
      Close.run(w.d, "pedro", %{request_id: req(), id: done, outcome: :done, reason: "ok"})

    all = search(w, "pedro", %{with_overdue: true, limit: 1, states: [:open, :done]})
    assert all.overdue == 2
    assert length(all.works) == 1

    assert %{overdue: 1} = search(w, "pedro", %{with_overdue: true, assignee: "ana"})
    assert %{overdue: 1} = search(w, "pedro", %{with_overdue: true, text: "Vencido 1"})
    assert %{overdue: 0} = search(w, "pedro", %{with_overdue: true, states: [:done]})
    _ = late
  end

  test "FT6 unassigned keeps the works nobody has, and author keeps those a person created" do
    w = world()
    create(w, "pedro", title: "De Pedro sin nadie")
    create(w, "pedro", title: "De Pedro para Ana", assignees: ["ana"])
    create(w, "marta", title: "De Marta sin nadie")

    assert ["De Marta sin nadie", "De Pedro sin nadie"] ==
             w |> search("marta", %{unassigned: true}) |> titles() |> Enum.sort()

    assert %{total: 1} = search(w, "marta", %{unassigned: true, author: "pedro"})
    assert %{total: 2} = search(w, "marta", %{author: "pedro"})
    assert %{total: 3} = search(w, "marta", %{unassigned: false})
  end
end
