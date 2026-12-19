defmodule Tejente.Knowledge.AreaLinksTest do
  # WB12: which areas depend on which (the map of the web).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Graph.Application.AreaLinks
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Contracts.Helpers

  defp scenario do
    w = setup()

    norm =
      active_claim(w,
        area: "regulations",
        text: "CTE DB-HE: maximum transmittance in zone B is 0.41."
      )

    wool =
      active_claim(w,
        area: "building-solutions",
        text: "Facade insulation uses 8 cm mineral wool in zone B."
      )

    bridge =
      active_claim(w,
        area: "building-solutions",
        text: "Thermal bridge detail for ventilated facades in zone B."
      )

    link(w, wool, norm)
    link(w, bridge, norm)
    link(w, bridge, wool)
    :ok = w.d.graph.add(tx(w.d), %{from: "project:benimaclet", to: wool, type: :uses})
    %{w: w, norm: norm, wool: wool}
  end

  test "WB12 counts the links between claims of different areas, not within one area or to external nodes" do
    %{w: w} = scenario()

    assert {:ok,
            %{links: [%{from: "building-solutions", to: "regulations", count: 2}], hidden: 0}} =
             AreaLinks.run(w.d, "ana")
  end

  test "WB12 a link to a claim the actor cannot see is counted as hidden, not shown" do
    w = setup()

    norm =
      active_claim(w,
        area: "regulations",
        text: "CTE DB-HE: maximum transmittance in zone B is 0.41."
      )

    secret =
      active_claim(w,
        area: "projects",
        text: "The partners agreed a secret bid.",
        visibility: "role:partner"
      )

    link(w, secret, norm)

    assert {:ok, %{links: [], hidden: 1}} = AreaLinks.run(w.d, "pedro")

    assert {:ok, %{links: [%{from: "projects", to: "regulations", count: 1}], hidden: 0}} =
             AreaLinks.run(w.d, "marta")
  end

  defp area(id, fields \\ []) do
    struct!(
      Area,
      Keyword.merge([id: id, owner: "role:site-manager", policy: policy([])], fields)
    )
  end

  # building-solutions > facades > windows, and building-solutions > roofs
  defp tree_scenario do
    w =
      Tejente.Knowledge.Test.Fixture.setup(
        areas: [
          area("regulations"),
          area("building-solutions"),
          area("facades", parent: "building-solutions"),
          area("windows", parent: "facades"),
          area("roofs", parent: "building-solutions")
        ]
      )

    claims(w, [
      {"norm", "regulations"},
      {"general", "building-solutions"},
      {"facade", "facades"},
      {"window", "windows"},
      {"roof", "roofs"}
    ])

    for {from, to} <- [
          {"facade", "norm"},
          {"window", "norm"},
          {"roof", "facade"},
          {"window", "roof"},
          {"window", "facade"},
          {"general", "roof"}
        ],
        do: link(w, from, to)

    w
  end

  defp claims(w, claims) do
    for {id, area} <- claims,
        do: :ok = w.d.claims.save(tx(w.d), Helpers.claim(id, area: area))
  end

  test "MG1 folds sub-areas into their first-level area and leaves out the links inside one" do
    w = tree_scenario()

    assert {:ok,
            %{links: [%{from: "building-solutions", to: "regulations", count: 2}], hidden: 0}} =
             AreaLinks.run(w.d, "ana")
  end

  test "MG1 with a root, counts the links between its children, with what is below each" do
    w = tree_scenario()

    assert {:ok,
            %{
              links: [
                %{from: "facades", to: "roofs", count: 1},
                %{from: "roofs", to: "facades", count: 1}
              ],
              hidden: 0
            }} = AreaLinks.run(w.d, "ana", %{root: "building-solutions"})

    assert {:error, %{code: :not_found}} = AreaLinks.run(w.d, "ana", %{root: "nowhere"})
  end

  test "MG1 an area the member cannot see is never named: its links count as hidden" do
    w =
      Tejente.Knowledge.Test.Fixture.setup(
        areas: [
          area("regulations"),
          area("partners",
            owner: "role:partner",
            policy: policy(default_visibility: "role:partner")
          ),
          area("partners-news", parent: "partners")
        ]
      )

    claims(w, [{"norm", "regulations"}, {"news", "partners-news"}])
    link(w, "news", "norm")

    assert {:ok, %{links: [], hidden: 1}} = AreaLinks.run(w.d, "pedro")

    assert {:ok, %{links: [%{from: "partners", to: "regulations", count: 1}], hidden: 0}} =
             AreaLinks.run(w.d, "marta")
  end

  test "MG12 answers without loading a claim" do
    %{w: w} = scenario()

    assert {:ok, %{links: [%{count: 2}]}} = AreaLinks.run(%{w.d | claims: nil}, "ana")
  end
end
