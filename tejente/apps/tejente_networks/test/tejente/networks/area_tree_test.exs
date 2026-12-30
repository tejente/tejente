defmodule Tejente.Networks.AreaTreeTest do
  # AR1: who may exist in the area tree and what may change.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Settings.Domain.AreaTree

  @top %{"id" => "building", "owner" => "role:site-manager"}
  @areas [@top, %{"id" => "facades", "parent" => "building", "owner" => "role:site-manager"}]

  defp area(fields), do: Map.merge(%{"owner" => "role:partner"}, fields)

  test "AR1 creates areas and sub-areas with a slug id, a role owner and an existing parent" do
    assert {:ok, [%{"id" => "projects"}]} = AreaTree.create([], [], area(%{"id" => "projects"}))

    assert {:ok, [_, _, %{"id" => "roofs", "parent" => "building"}]} =
             AreaTree.create(@areas, [], area(%{"id" => "roofs", "parent" => "building"}))
  end

  test "AR1 refuses a bad id, a repeated id, a reserved id, a missing parent and a bad owner" do
    assert {:error, :invalid_id} = AreaTree.create([], [], area(%{"id" => "Bad Id"}))
    assert {:error, :invalid_id} = AreaTree.create([], [], area(%{"id" => nil}))
    assert {:error, :duplicate_id} = AreaTree.create(@areas, [], area(%{"id" => "building"}))
    assert {:error, :reserved_id} = AreaTree.create(@areas, ["old"], area(%{"id" => "old"}))

    assert {:error, :parent_not_found} =
             AreaTree.create(@areas, [], area(%{"id" => "x", "parent" => "nope"}))

    assert {:error, :invalid_owner} =
             AreaTree.create([], [], %{"id" => "x", "owner" => "partner"})

    assert {:error, :invalid_owner} =
             AreaTree.create([], [], %{"id" => "x", "owner" => "role:a", "steward" => "b"})
  end

  test "AR1 a new id has at most 200 characters" do
    longest = String.duplicate("a", 200)

    assert {:ok, [%{"id" => ^longest}]} = AreaTree.create([], [], area(%{"id" => longest}))
    assert {:error, :id_too_long} = AreaTree.create([], [], area(%{"id" => longest <> "a"}))
    assert {:error, :id_too_long} = AreaTree.new_ids(@areas ++ [%{"id" => longest <> "a"}])
    assert AreaTree.new_ids(@areas ++ [%{"id" => longest}, %{}]) == :ok
  end

  test "AR1 an area with a longer id from before is edited, and others are made under it" do
    long = String.duplicate("a", 201)
    areas = [%{"id" => long, "owner" => "role:site-manager"}]

    assert {:ok, [%{"owner" => "role:other"}]} =
             AreaTree.update(areas, long, %{"owner" => "role:other"})

    assert {:ok, [_, %{"id" => "roofs"}]} =
             AreaTree.create(areas, [], area(%{"id" => "roofs", "parent" => long}))
  end

  test "AR1 the tree is at most five levels deep" do
    chain =
      for n <- 1..5, do: area(%{"id" => "a#{n}", "parent" => if(n > 1, do: "a#{n - 1}")})

    assert {:error, :too_deep} =
             AreaTree.create(chain, [], area(%{"id" => "a6", "parent" => "a5"}))

    assert {:ok, _} =
             AreaTree.create(Enum.take(chain, 4), [], area(%{"id" => "a5", "parent" => "a4"}))

    assert AreaTree.depth(chain, "a5") == 5
  end

  test "AR1 update changes owner, steward and policy but never id, parent or status" do
    assert {:ok, areas} =
             AreaTree.update(@areas, "building", %{
               "owner" => "role:partner",
               "policy" => %{"level" => "open"}
             })

    assert %{"owner" => "role:partner", "policy" => %{"level" => "open"}} =
             Enum.find(areas, &(&1["id"] == "building"))

    for field <- ~w(id parent status),
        do:
          assert(
            {:error, :immutable_field} = AreaTree.update(@areas, "building", %{field => "x"})
          )

    assert {:error, :unknown_field} = AreaTree.update(@areas, "building", %{"colour" => "red"})
    assert {:error, :invalid_owner} = AreaTree.update(@areas, "building", %{"owner" => "nobody"})
    assert {:error, :not_found} = AreaTree.update(@areas, "nope", %{"owner" => "role:a"})
  end

  test "AR10 an area says what it is for, in at most 1000 characters" do
    note = "Product decisions. Store only what still matters in three months."

    assert {:ok, [%{"description" => ^note}]} =
             AreaTree.create([], [], area(%{"id" => "product", "description" => note}))

    assert {:ok, areas} = AreaTree.update(@areas, "building", %{"description" => note})
    assert %{"description" => ^note} = Enum.find(areas, &(&1["id"] == "building"))
    assert {:ok, _} = AreaTree.update(areas, "building", %{"description" => nil})

    long = String.duplicate("a", 1001)

    for bad <- [long, 7] do
      assert {:error, :invalid_description} =
               AreaTree.update(@areas, "building", %{"description" => bad})

      assert {:error, :invalid_description} =
               AreaTree.create([], [], area(%{"id" => "x", "description" => bad}))
    end
  end

  test "AR1 an area with sub-areas cannot be retired; a leaf is marked, then removed, or reopened" do
    assert {:error, :has_children} = AreaTree.begin_retirement(@areas, "building")
    assert {:ok, marked} = AreaTree.begin_retirement(@areas, "facades")
    assert %{"status" => "retiring"} = Enum.find(marked, &(&1["id"] == "facades"))

    assert {:error, :retiring} = AreaTree.begin_retirement(marked, "facades")
    assert {:error, :retiring} = AreaTree.update(marked, "facades", %{"owner" => "role:a"})

    assert {:error, :parent_retiring} =
             AreaTree.create(marked, [], area(%{"id" => "x", "parent" => "facades"}))

    assert {:ok, reopened} = AreaTree.reopen(marked, "facades")
    assert reopened == @areas

    assert {:ok, [%{"id" => "building"}]} = AreaTree.remove(marked, "facades")
    assert {:error, :not_retiring} = AreaTree.remove(@areas, "facades")
    assert {:error, :not_retiring} = AreaTree.reopen(@areas, "facades")
  end
end
