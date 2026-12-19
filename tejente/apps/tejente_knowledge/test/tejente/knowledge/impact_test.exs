defmodule Tejente.Knowledge.ImpactTest do
  # MG7 and MG12: what changing a claim would put in doubt, counted without loading the claims.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [setup: 0, tx: 1, link: 3, link: 4, db: 1]

  alias Tejente.Knowledge.Graph.Application.Impact
  alias Tejente.Knowledge.History.Application.Trace
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.SpyClaimStore

  defp world(claims) do
    w = setup()

    for {id, fields} <- claims do
      :ok = w.d.claims.save(tx(w.d), Helpers.claim(id, fields))
    end

    w
  end

  defp claims(ids, fields \\ []), do: Enum.map(ids, &{&1, fields})

  # marta sees everything here; luis cannot see the claim restricted to the partners
  defp hub do
    w =
      world(
        claims(~w(claim_root claim_direct claim_applied)) ++
          [
            {"claim_far", [area: "building-solutions", owner: "role:site-manager"]},
            {"claim_secret",
             [area: "projects", visibility: "role:partner", owner: "role:partner"]}
          ]
      )

    link(w, "claim_direct", "claim_root")
    link(w, "claim_far", "claim_direct", :uses)
    link(w, "claim_secret", "claim_root")
    link(w, "claim_applied", "claim_root", :applies)
    link(w, "project:external", "claim_root")
    w
  end

  defp impact(w, actor, fields \\ %{}),
    do: Impact.run(w.d, actor, Map.merge(%{id: "claim_root"}, fields))

  test "MG7 counts the claims, areas and owners a change reaches, and apart those not seen" do
    w = hub()
    before = db(w)

    assert {:ok, %{claims: 3, areas: 2, hidden: 1, owners: owners, marked: marked}} =
             impact(w, "luis")

    assert length(owners) == 2
    refute "role:partner" in owners
    assert marked == MapSet.new()
    assert db(w) == before
  end

  test "MG7 counts the same as the walk of trace to depth 10" do
    w = hub()

    for types <- [nil, [:depends_on, :uses]], actor <- ~w(luis marta) do
      {:ok, trace} =
        Trace.run(w.d, actor, %{id: "claim_root", direction: :down, depth: 10, types: types})

      seen = for %{claim: c} <- trace.nodes, do: c
      {:ok, found} = impact(w, actor, %{types: types})

      assert found.claims == length(seen)
      assert found.hidden == trace.hidden
      assert found.areas == seen |> Enum.uniq_by(& &1.area) |> length()
      assert found.owners == seen |> Enum.map(& &1.owner) |> Enum.uniq() |> Enum.sort()
    end
  end

  test "MG7 says which of the claims asked about would be reached, never one not seen" do
    watch = ~w(claim_direct claim_secret claim_applied claim_absent)

    assert {:ok, %{marked: marked}} =
             impact(hub(), "luis", %{types: [:depends_on, :uses], watch: watch})

    assert marked == MapSet.new(["claim_direct"])
  end

  test "MG12 loads whole only the claim in the centre" do
    w = hub()
    d = %{w.d | claims: SpyClaimStore}

    assert {:ok, _} = Impact.run(d, "luis", %{id: "claim_root", watch: ["claim_direct"]})
    assert SpyClaimStore.loaded() == ["claim_root"]
  end

  test "MG7 a claim the member cannot see has no impact to tell" do
    assert {:error, %{code: :not_found}} = impact(hub(), "luis", %{id: "claim_secret"})
  end
end
