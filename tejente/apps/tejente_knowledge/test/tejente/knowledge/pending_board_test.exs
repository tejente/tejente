defmodule Tejente.Knowledge.PendingBoardTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Pending.Domain.{Board, Item}

  @t0 ~U[2026-12-01 10:00:00Z]
  @types [:handoff, :decision, :gap, :work, :document, :expiring]

  defp at(days), do: DateTime.add(@t0, days * 86_400)

  defp item(type, id, urgency, since, extra \\ []),
    do: struct!(Item, [type: type, id: id, urgency: urgency, since: at(since)] ++ extra)

  defp mixed do
    [
      item(:document, "doc", :normal, 1),
      item(:gap, "gap", :normal, 0),
      item(:expiring, "late", :expires, 0, expires_at: at(20)),
      item(:expiring, "soon", :expires, 5, expires_at: at(9)),
      item(:handoff, "h", :blocks, 3, expires_at: at(14)),
      item(:decision, "p", :blocks, 2),
      item(:work, "w", :normal, 2)
    ]
  end

  test "PN3 orders what blocks, then what expires by date, then the rest by age" do
    assert mixed() |> Board.sort() |> Enum.map(& &1.id) == ~w(p h soon late gap doc w)
  end

  test "PN3 totals by type and urgency do not depend on the page" do
    totals = Board.totals(mixed(), @types)

    assert %{total: 7, by_type: %{expiring: 2, handoff: 1, decision: 1}} = totals
    assert totals.by_urgency == %{blocks: 2, expires: 2, normal: 3}
  end

  test "PN3 the pages of thousands of items neither repeat nor skip and add up to the total" do
    items =
      for n <- 1..5000 do
        type = Enum.at(@types, rem(n, 6))
        urgency = Enum.at([:blocks, :expires, :normal], rem(n, 3))
        item(type, "i#{n}", urgency, rem(n, 37), expires_at: at(rem(n, 11)))
      end

    sorted = Board.sort(items)

    pages =
      Stream.unfold({:start, nil}, fn
        {:done, _} ->
          nil

        {_, from} ->
          {page, next} = Board.page(sorted, from, 20)
          {page, {if(next, do: :more, else: :done), next}}
      end)
      |> Enum.to_list()

    seen = Enum.flat_map(pages, & &1)
    assert length(seen) == 5000
    assert Enum.map(seen, & &1.id) == Enum.map(sorted, & &1.id)
    assert hd(pages) == Enum.take(sorted, 20)
  end

  test "PN3 an item with no date goes last and keeps its key from one call to the next" do
    items = [%Item{type: :gap, id: "b", since: nil, urgency: :normal} | mixed()]
    sorted = Board.sort(items)

    assert List.last(sorted).id == "b"
    assert Board.key(List.last(sorted)) == Board.key(List.last(Board.sort(items)))
  end

  test "PN3 an item closed between two pages does not move the next one" do
    sorted = Board.sort(mixed())
    {first, next} = Board.page(sorted, nil, 2)
    {second, _} = Board.page(sorted -- [hd(first)], next, 2)
    assert Enum.map(second, & &1.id) == ~w(soon late)
  end

  test "PN4 filters by type and area" do
    items = [item(:gap, "a", :normal, 0, area: "x"), item(:work, "b", :normal, 0, area: "y")]

    assert [%{id: "a"}] = Board.filter(items, [:gap], nil)
    assert [%{id: "b"}] = Board.filter(items, nil, "y")
    assert [] = Board.filter(items, [:gap], "y")
    assert Board.filter(items, [], nil) == items
  end

  test "PN6 drops what another item covers" do
    items = [
      item(:work, "w", :blocks, 0, covers: [{:handoff, "h1"}]),
      item(:handoff, "h1", :blocks, 0),
      item(:handoff, "h2", :blocks, 0)
    ]

    assert items |> Board.merge() |> Enum.map(& &1.id) == ~w(w h2)
  end

  test "PN5 the digest names the oldest and the next to lapse of each type" do
    assert [handoff, decision | rest] = Board.digest(mixed(), @types)
    assert %{type: :handoff, total: 1, next_expiry: %{id: "h"}} = handoff
    assert %{type: :decision, next_expiry: nil} = decision

    assert %{oldest: %{id: "late"}, next_expiry: %{id: "soon"}} =
             Enum.find(rest, &(&1.type == :expiring))
  end

  test "PN3 groups the page by urgency and type, keeping the order" do
    groups =
      [
        item(:decision, "a", :blocks, 0),
        item(:handoff, "b", :blocks, 1),
        item(:decision, "c", :blocks, 2),
        item(:work, "d", :normal, 0)
      ]
      |> Board.group()

    assert Enum.map(groups, &{&1.type, Enum.map(&1.items, fn i -> i.id end)}) ==
             [{:decision, ~w(a c)}, {:handoff, ~w(b)}, {:work, ~w(d)}]
  end
end
