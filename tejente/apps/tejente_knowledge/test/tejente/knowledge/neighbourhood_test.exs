defmodule Tejente.Knowledge.NeighbourhoodTest do
  # MG5: a claim in the centre and its neighbours (the map of the web).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [setup: 0, tx: 1, link: 3, link: 4]

  alias Tejente.Knowledge.Graph.Application.Neighbourhood
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.SpyClaimStore

  defp world(claims) do
    w = setup()

    for claim <- claims do
      {id, fields} = claim
      :ok = w.d.claims.save(tx(w.d), Helpers.claim(id, fields))
    end

    w
  end

  defp claims(ids, fields \\ []), do: Enum.map(ids, &{&1, fields})

  # `count` claims that depend on `target`, named "<target>-<n>".
  defp dependents(w, target, count, fields \\ []) do
    for n <- 1..count//1 do
      id = "#{target}-#{n}"
      :ok = w.d.claims.save(tx(w.d), Helpers.claim(id, fields))
      link(w, id, target)
    end
  end

  defp ids(side), do: Enum.map(side.shown, & &1.id)

  defp neighbourhood(w, actor, id, fields \\ %{}),
    do: Neighbourhood.run(w.d, actor, Map.put(fields, :id, id))

  test "MG5 shows the claim with up to three it relies on and three that rely on it, ranked by their dependents" do
    w = world(claims(~w(centre base-a base-b base-c base-d use-a use-b use-c use-d)))

    for base <- ~w(base-a base-b base-c base-d), do: link(w, "centre", base)
    for use <- ~w(use-a use-b use-c use-d), do: link(w, use, "centre")
    dependents(w, "base-c", 2)
    dependents(w, "base-b", 1)
    dependents(w, "use-d", 3)
    dependents(w, "use-b", 1)

    assert {:ok, n} = neighbourhood(w, "luis", "centre")

    assert %{id: "centre", area: "regulations", state: :active, text: "Text of centre"} = n.centre
    assert ids(n.up) == ["base-c", "base-b", "base-a"]
    assert ids(n.down) == ["use-d", "use-b", "use-a"]
    assert Enum.map(n.down.shown, & &1.dependents) == [3, 1, 0]
    assert Enum.map(n.down.shown, & &1.link) == [:depends_on, :depends_on, :depends_on]
    # base-c and base-b are also used by the two and one claims added above
    assert Enum.map(n.up.shown, & &1.dependents) == [3, 2, 1]
    assert n.up.total == 4
    assert n.down.total == 4
  end

  test "MG5 summarises the neighbours it does not show by area, largest first" do
    w = world(claims(~w(centre)))
    dependents(w, "centre", 4)

    for {area, count} <- [{"building-solutions", 1}, {"projects", 2}], n <- 1..count do
      id = "#{area}-#{n}"
      :ok = w.d.claims.save(tx(w.d), Helpers.claim(id, area: area))
      link(w, id, "centre")
    end

    assert {:ok, %{down: down}} = neighbourhood(w, "luis", "centre", %{per_side: 2})

    # ties in dependents keep the order of the ids
    assert ids(down) == ["building-solutions-1", "centre-1"]
    assert down.by_area == [%{area: "regulations", count: 3}, %{area: "projects", count: 2}]
    assert down.total == 7
    assert down.hidden == 0
  end

  test "MG5 counts the neighbours the member cannot see without naming them or their area" do
    w = world(claims(~w(centre shown)))
    link(w, "shown", "centre")
    dependents(w, "centre", 2, area: "projects", visibility: "role:partner")

    assert {:ok, %{down: down}} = neighbourhood(w, "pedro", "centre")

    assert %{total: 3, hidden: 2, by_area: []} = down
    assert ids(down) == ["shown"]
    refute inspect(down) =~ "projects"

    assert {:ok, %{down: %{hidden: 0, shown: [_, _, _]}}} = neighbourhood(w, "marta", "centre")
  end

  test "MG5 ranks by the dependents the member can see" do
    w = world(claims(~w(centre quiet popular)))
    link(w, "quiet", "centre")
    link(w, "popular", "centre")
    dependents(w, "popular", 5, area: "projects", visibility: "role:partner")
    dependents(w, "quiet", 1)

    assert {:ok, %{down: down}} = neighbourhood(w, "pedro", "centre")
    assert ids(down) == ["quiet", "popular"]
    assert Enum.map(down.shown, & &1.dependents) == [1, 0]

    assert {:ok, %{down: down}} = neighbourhood(w, "marta", "centre")
    assert ids(down) == ["popular", "quiet"]
  end

  test "MG5 loads whole only the claim in the centre and the ones it shows" do
    w = world(claims(~w(centre)))
    dependents(w, "centre", 20)
    d = %{w.d | claims: SpyClaimStore}

    assert {:ok, %{down: %{total: 20, shown: shown}}} =
             Neighbourhood.run(d, "luis", %{id: "centre"})

    assert length(shown) == 3
    assert Enum.sort(SpyClaimStore.loaded()) == Enum.sort(["centre" | Enum.map(shown, & &1.id)])
  end

  test "MG5 external nodes are not neighbours" do
    w = world(claims(~w(centre)))
    link(w, "project:benimaclet", "centre", :uses)
    link(w, "centre", "project:other")

    assert {:ok, %{up: %{total: 0, shown: []}, down: %{total: 0, shown: []}}} =
             neighbourhood(w, "luis", "centre")
  end

  test "MG5 a claim the member cannot see does not exist" do
    w = world([{"secret", [area: "projects", visibility: "role:partner"]}])

    assert {:error, %{code: :not_found}} = neighbourhood(w, "pedro", "secret")
    assert {:error, %{code: :not_found}} = neighbourhood(w, "pedro", "no-such-claim")
  end

  test "MG5 never shows more than three per side" do
    w = world(claims(~w(centre)))

    for per_side <- [0, 4, "3"] do
      assert {:error, %{code: :invalid_input}} =
               neighbourhood(w, "luis", "centre", %{per_side: per_side})
    end
  end
end
