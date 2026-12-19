defmodule Tejente.Knowledge.Shared.Domain.AreaTreePropertiesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Tejente.Knowledge.Shared.Domain.AreaTree

  @ids ~w(a b c d e f)

  defp area(id, parent, visibility \\ "internal", forbidden \\ []),
    do: %{
      id: id,
      parent: parent,
      policy: %{default_visibility: visibility, forbidden_data: forbidden}
    }

  # parents point to earlier ids only: a forest, no cycle
  defp forest do
    gen all(parents <- fixed_list(Enum.with_index(@ids, fn _id, i -> parent_of(i) end))) do
      @ids |> Enum.zip(parents) |> Enum.map(fn {id, parent} -> area(id, parent) end)
    end
  end

  defp parent_of(0), do: constant(nil)
  defp parent_of(i), do: one_of([constant(nil), member_of(Enum.take(@ids, i))])

  defp cyclic?(areas) do
    parents = Map.new(areas, &{&1.id, &1.parent})

    Enum.any?(areas, fn a ->
      Stream.iterate(a.parent, &Map.get(parents, &1))
      |> Enum.take(length(areas) + 1)
      |> Enum.member?(a.id)
    end)
  end

  defp cycle_messages(areas),
    do: areas |> AreaTree.validate() |> Enum.filter(&(&1.message == "cycle in the area tree"))

  property "CL5 a forest never reports a cycle" do
    check all(areas <- forest()) do
      assert cycle_messages(areas) == []
    end
  end

  property "CL5 any tree with a cycle is rejected" do
    check all(
            areas <- forest(),
            from <- member_of(@ids),
            to <- member_of(@ids)
          ) do
      # re-point one area: it may close a cycle
      areas = Enum.map(areas, fn a -> if a.id == from, do: %{a | parent: to}, else: a end)
      assert cycle_messages(areas) != [] == cyclic?(areas)
    end
  end

  property "CL5 a child less restrictive than its parent is rejected" do
    visibility = member_of(~w(public internal partners clients))

    check all(
            parent_v <- visibility,
            child_v <- visibility,
            parent_f <- map(list_of(member_of(~w(email phone)), max_length: 2), &Enum.uniq/1),
            child_f <- map(list_of(member_of(~w(email phone)), max_length: 2), &Enum.uniq/1)
          ) do
      rank = fn v -> Map.get(%{"public" => 0, "internal" => 1}, v, 2) end

      looser =
        rank.(child_v) < rank.(parent_v) or
          (rank.(child_v) == 2 and rank.(parent_v) == 2 and child_v != parent_v)

      missing = parent_f -- child_f

      violations =
        AreaTree.validate([area("p", nil, parent_v, parent_f), area("c", "p", child_v, child_f)])

      assert violations != [] == (looser or missing != [])
    end
  end
end
