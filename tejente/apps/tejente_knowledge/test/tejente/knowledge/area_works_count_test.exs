defmodule Tejente.Knowledge.AreaWorksCountTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Subscriptions.Application.ListAreas
  alias Tejente.Knowledge.Work.Application.{Close, Create}

  defp work(w, area, title) do
    {:ok, %{work_id: id}} =
      Create.run(w.d, "marta", %{request_id: req(), area: area, title: title})

    id
  end

  defp areas_of(w, cmd \\ %{}, opts) do
    {:ok, areas} = ListAreas.run(w.d, "marta", cmd, opts)
    Map.new(areas, &{&1.id, &1})
  end

  test "DG15 the open works of each area are counted only when asked for" do
    w = setup()
    first = work(w, "projects", "one")
    work(w, "projects", "two")

    assert areas_of(w, %{works: true})["projects"].counts.open_works == 2
    assert areas_of(w, %{works: true})["regulations"].counts.open_works == 0
    refute Map.has_key?(areas_of(w, %{})["projects"].counts, :open_works)

    {:ok, _} =
      Close.run(w.d, "marta", %{request_id: req(), id: first, outcome: :done, reason: "Done."})

    assert areas_of(w, %{works: true})["projects"].counts.open_works == 1
  end
end
