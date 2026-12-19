defmodule Tejente.Knowledge.FindPathsTest do
  # MG6: the path between two claims (the map of the web).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [setup: 0, tx: 1, link: 3, link: 4]

  alias Tejente.Knowledge.Graph.Application.FindPaths
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.SpyClaimStore

  @secret [area: "projects", visibility: "role:partner"]

  defp world(claims) do
    w = setup()

    for claim <- claims do
      {id, fields} = claim
      :ok = w.d.claims.save(tx(w.d), Helpers.claim(id, fields))
    end

    w
  end

  defp claims(ids, fields \\ []), do: Enum.map(ids, &{&1, fields})

  # links each claim to the next one: the first relies on the second, and so on
  defp chain(w, ids) do
    ids |> Enum.chunk_every(2, 1, :discard) |> Enum.each(fn [a, b] -> link(w, a, b) end)
    w
  end

  defp find(w, actor, from, to, fields \\ %{}),
    do: FindPaths.run(w.d, actor, Map.merge(%{from: from, to: to}, fields))

  defp ids(path), do: Enum.map(path.steps, & &1.id)

  test "MG6 shows the path step by step with area, owner, expiry and the kind of each link" do
    w =
      world([
        {"plan", area: "projects", owner: "marta", valid_until: ~U[2027-03-01 00:00:00Z]},
        {"detail", area: "building-solutions", owner: "ana", state: :active},
        {"norm", []}
      ])

    link(w, "plan", "detail", :applies)
    link(w, "detail", "norm", :translates)

    assert {:ok, found} = find(w, "luis", "plan", "norm")

    assert %{from: %{id: "plan"}, to: %{id: "norm"}, hidden_paths: 0, more_hidden: false} = found
    assert [path] = found.paths
    assert path.hops == 2
    assert path.areas == ["projects", "building-solutions", "regulations"]
    assert Enum.map(path.steps, & &1.link) == [:applies, :translates, nil]

    expires = ~U[2027-03-01 00:00:00Z]

    assert [
             %{id: "plan", area: "projects", owner: "marta", valid_until: ^expires},
             %{id: "detail", area: "building-solutions", owner: "ana", text: "Text of detail"},
             %{id: "norm", valid_until: nil, state: :active}
           ] = path.steps
  end

  test "MG6 gives the three shortest paths, shortest first" do
    w = world(claims(~w(a b c d e f g h z)))
    chain(w, ~w(a b z))
    chain(w, ~w(a c d z))
    chain(w, ~w(a e f z))
    chain(w, ~w(a g h b z))

    assert {:ok, %{paths: paths}} = find(w, "luis", "a", "z")

    assert Enum.map(paths, &ids/1) == [~w(a b z), ~w(a c d z), ~w(a e f z)]
    assert Enum.map(paths, & &1.hops) == [2, 3, 3]

    assert {:ok, %{paths: [only]}} = find(w, "luis", "a", "z", %{max: 1})
    assert ids(only) == ~w(a b z)
  end

  test "MG6 counts a path once however many links join two of its claims" do
    w = world(claims(~w(a b)))
    link(w, "a", "b", :uses)
    link(w, "a", "b", :depends_on)

    assert {:ok, %{paths: [%{steps: [%{link: :depends_on}, _]}]}} = find(w, "luis", "a", "b")
  end

  test "MG6 follows the links from a claim to what it relies on, not the other way" do
    w = world(claims(~w(a b c)))
    chain(w, ~w(a b c))

    assert {:ok, %{paths: [_]}} = find(w, "luis", "a", "c")
    assert {:ok, %{paths: [], hidden_paths: 0}} = find(w, "luis", "c", "a")
  end

  test "MG6 says when there is no path" do
    w = world(claims(~w(a b c d)))
    link(w, "a", "b")
    link(w, "c", "d")

    assert {:ok, %{paths: [], hidden_paths: 0, more_hidden: false}} = find(w, "luis", "a", "d")
  end

  test "MG6 follows a path up to ten steps and no further" do
    ids = Enum.map(0..11, &"n#{&1}")
    w = world(claims(ids))
    chain(w, ids)

    assert {:ok, %{paths: [%{hops: 10}]}} = find(w, "luis", "n0", "n10")
    assert {:ok, %{paths: []}} = find(w, "luis", "n0", "n11")
    assert {:ok, %{paths: []}} = find(w, "luis", "n0", "n5", %{depth: 4})
    assert {:ok, %{paths: [%{hops: 5}]}} = find(w, "luis", "n0", "n5", %{depth: 5})
  end

  test "MG6 never passes twice through a claim of a cycle" do
    w = world(claims(~w(a b c d z)))
    chain(w, ~w(a b c z))
    link(w, "b", "a", :uses)
    link(w, "c", "b", :uses)
    link(w, "c", "d", :uses)
    link(w, "d", "b", :uses)

    assert {:ok, %{paths: paths}} = find(w, "luis", "a", "z")
    assert Enum.map(paths, &ids/1) == [~w(a b c z)]
  end

  test "MG6 marks the paths through suspect claims and their weakest step, the first to expire" do
    w =
      world([
        {"a", valid_until: ~U[2027-12-31 00:00:00Z]},
        {"doubted", state: :suspect, valid_until: ~U[2027-06-30 00:00:00Z]},
        {"sound", []},
        {"z", []}
      ])

    chain(w, ~w(a doubted z))
    chain(w, ~w(a sound z))

    assert {:ok, %{paths: [first, second]}} = find(w, "luis", "a", "z")

    assert ids(first) == ~w(a doubted z)
    assert first.doubtful == 1
    assert first.weakest == "doubted"
    assert second.doubtful == 0
    assert second.weakest == "a"
  end

  test "MG6 a path where nothing expires has no weakest step" do
    w = world(claims(~w(a z)))
    link(w, "a", "z")

    assert {:ok, %{paths: [%{weakest: nil}]}} = find(w, "luis", "a", "z")
  end

  test "MG6 counts the paths through claims the member cannot see without naming them" do
    w = world(claims(~w(a open z)) ++ [{"secret", @secret}])
    chain(w, ~w(a secret z))
    chain(w, ~w(a open z))

    assert {:ok, %{paths: [path], hidden_paths: 1, more_hidden: false} = found} =
             find(w, "pedro", "a", "z")

    assert ids(path) == ~w(a open z)
    refute inspect(found) =~ "secret"
    refute inspect(found) =~ "projects"

    assert {:ok, %{paths: [_, _], hidden_paths: 0}} = find(w, "marta", "a", "z")
  end

  test "MG6 a path that only exists through hidden claims is counted, not shown" do
    w = world(claims(~w(a b z)) ++ [{"secret", @secret}])
    chain(w, ~w(a secret b z))

    assert {:ok, %{paths: [], hidden_paths: 1}} = find(w, "pedro", "a", "z")
  end

  test "MG6 with three paths shown, counts only the hidden ones no longer than the third" do
    w =
      world(
        claims(~w(a b c d e f z)) ++
          Enum.map(~w(s1 s2 s3 s4), &{&1, @secret})
      )

    chain(w, ~w(a b z))
    chain(w, ~w(a c z))
    chain(w, ~w(a d e z))
    # as short as the third: counted
    chain(w, ~w(a s1 s2 z))
    # longer than the third: not counted
    chain(w, ~w(a s3 s4 f z))

    assert {:ok, %{paths: [_, _, _], hidden_paths: 1}} = find(w, "pedro", "a", "z")
  end

  test "MG6 stops counting hidden paths at ten and says there are more" do
    hidden = Enum.map(1..11, &"s#{&1}")
    w = world(claims(~w(a z)) ++ claims(hidden, @secret))
    for id <- hidden, do: chain(w, ["a", id, "z"])

    assert {:ok, %{paths: [], hidden_paths: 10, more_hidden: true}} = find(w, "pedro", "a", "z")
  end

  test "MG6 external nodes are not steps of a path" do
    w = world(claims(~w(a z)))
    link(w, "a", "project:benimaclet", :uses)
    link(w, "project:benimaclet", "z", :uses)

    assert {:ok, %{paths: [], hidden_paths: 0}} = find(w, "luis", "a", "z")
  end

  test "MG6 an end the member cannot see does not exist" do
    w = world(claims(~w(a)) ++ [{"secret", @secret}])

    for {from, to} <- [{"a", "secret"}, {"secret", "a"}, {"a", "no-such-claim"}] do
      assert {:error, %{code: :not_found}} = find(w, "pedro", from, to)
    end
  end

  test "MG6 needs two different claims, at most three paths and ten steps" do
    w = world(claims(~w(a z)))

    assert {:error, %{code: :invalid_input}} = find(w, "luis", "a", "a")

    for fields <- [%{max: 0}, %{max: 4}, %{depth: 0}, %{depth: 11}, %{max: "3"}] do
      assert {:error, %{code: :invalid_input}} = find(w, "luis", "a", "z", fields)
    end
  end

  test "MG12 loads whole only the two ends and the claims on the paths shown" do
    ids = ~w(a b z)
    w = world(claims(ids ++ Enum.map(1..20, &"other-#{&1}")))
    chain(w, ids)
    for n <- 1..20, do: link(w, "other-#{n}", "b")
    d = %{w.d | claims: SpyClaimStore}

    assert {:ok, %{paths: [_]}} = FindPaths.run(d, "luis", %{from: "a", to: "z"})
    assert Enum.sort(Enum.uniq(SpyClaimStore.loaded())) == ids
  end
end
