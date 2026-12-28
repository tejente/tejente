defmodule Tejente.Knowledge.Postgres.UndoTest do
  # PostgreSQL only (SPRINT-141): an undone archive and an undone rejection over the Ecto adapters.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, only: [req: 0, link: 3]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Test.DryRunWorld, as: World
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    %{w: Postgres.world()}
  end

  defp decide(w, actor, cmd) do
    {:ok, %{results: [item]}} = Decide.run(w.d, actor, Map.put(cmd, :request_id, req()))
    item
  end

  defp found(w, text) do
    {:ok, %{results: results}} = Search.run(w.d, "ana", %{question: text})
    Enum.map(results, & &1.id)
  end

  test "DE21 an archived claim returns, search finds it and its dependent recovers", %{w: w} do
    text = "Roofs are built with a double membrane."
    id = World.claim_in(w, "building-solutions", text)
    wall = World.claim_in(w, "building-solutions", "Walls use the membrane of the roof.")
    link(w, wall, id)
    before = w.d.claims.get(w.d.scope, id)

    assert %{ok: true} = decide(w, "ana", %{ids: [id], action: :archive, reason: "Wrong."})
    refute id in found(w, text)

    assert %{ok: true} = decide(w, "ana", %{ids: [id], action: :undo, reason: "The other one."})
    assert w.d.claims.get(w.d.scope, id) == before
    assert w.d.claims.get(w.d.scope, wall).state == :active
    assert id in found(w, text)

    types = w.d.events.read(w.d.scope, %{stream: "claim:#{id}"}) |> Enum.map(& &1.type)
    assert Enum.take(types, -2) == ["ClaimArchived", "ClaimArchiveUndone"]
  end

  test "DE25 an undone rejection takes its example out and gives the gap back", %{w: w} do
    id = World.propose(w, "pedro", area: "building-solutions", text: "Doors open outwards.")
    stored = w.d.claims.get(w.d.scope, id)

    :ok =
      w.d.uow.in_area(w.d.scope, stored.area, &w.d.claims.save(&1, %{stored | origin: :import}))

    World.gap(w, "gap_refused", state: :proposed, proposal: id)

    assert %{ok: true} = decide(w, "ana", %{ids: [id], action: :reject, reason: "Not so."})
    assert [%{claim: ^id}] = w.d.guides.similar(w.d.scope, "building-solutions", "x", 5)

    assert %{ok: true} = decide(w, "ana", %{ids: [id], action: :undo, reason: "It is so."})
    assert w.d.guides.similar(w.d.scope, "building-solutions", "x", 5) == []
    assert %{state: :proposed, proposal: ^id} = w.d.gaps.get(w.d.scope, "gap_refused")
    assert w.d.claims.get(w.d.scope, id).state == :proposed
  end

  test "DE29 two undos at once write one", %{w: w} do
    id = World.claim_in(w, "building-solutions", "Gutters are cleaned twice a year.")
    assert %{ok: true} = decide(w, "ana", %{ids: [id], action: :archive, reason: "Wrong."})

    results =
      1..2
      |> Enum.map(fn _ ->
        Task.async(fn -> decide(w, "ana", %{ids: [id], action: :undo, reason: "Wrong one."}) end)
      end)
      |> Task.await_many()

    assert [false, true] == results |> Enum.map(& &1.ok) |> Enum.sort()

    types = w.d.events.read(w.d.scope, %{stream: "claim:#{id}"}) |> Enum.map(& &1.type)
    assert Enum.count(types, &(&1 == "ClaimArchiveUndone")) == 1
  end

  # the walk over the stored events: links, causes and a merge as the adapter gives them back
  test "DE23 what a link passed on and what a merge moved come back from the stored events", %{
    w: w
  } do
    [id, a, x, y, stranger] =
      for name <- ~w(wall roof beam pillar slab),
          do: World.claim_in(w, "building-solutions", "The #{name} is checked yearly.")

    depend = fn from, to ->
      cmd = %{request_id: req(), from: from, to: to, type: :depends_on}
      {:ok, _} = Link.run(w.d, "ana", cmd)
    end

    change = fn about ->
      text = "Revised: #{about}."
      fields = [area: "building-solutions", type: :change, about: about, text: text]
      candidate = World.propose(w, "pedro", fields)
      assert %{ok: true} = decide(w, "ana", %{ids: [candidate], action: :approve})
    end

    depend.(id, a)
    depend.(x, y)
    assert %{ok: true} = decide(w, "ana", %{ids: [id], action: :archive, reason: "Wrong."})
    change.(y)
    depend.(a, x)
    assert %{ok: true} = decide(w, "ana", %{ids: [a], action: :renew})
    change.(stranger)

    assert %{ok: true} = decide(w, "ana", %{ids: [stranger], action: :merge, merge_into: a})
    assert %{ok: true} = decide(w, "ana", %{ids: [id], action: :undo, reason: "Back."})

    assert [%{root: ^y, origin: :change}] = w.d.claims.get(w.d.scope, id).suspicion_causes
  end

  test "DE23 the events a deletion left with no data do not stop an undo", %{w: w} do
    id = Tejente.Knowledge.Test.UndoAfterPurge.build(w)
    assert %{ok: true} = decide(w, "ana", %{ids: [id], action: :undo, reason: "Back."})
    assert %{state: :active, suspicion_causes: []} = w.d.claims.get(w.d.scope, id)
  end
end
