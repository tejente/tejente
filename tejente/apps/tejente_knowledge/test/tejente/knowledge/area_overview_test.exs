defmodule Tejente.Knowledge.AreaOverviewTest do
  # MG3: what there is inside an area (the map of the web).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.AreaWorld

  alias Tejente.Knowledge.Search.Application.AreaOverview
  alias Tejente.Knowledge.Test.SpyClaimStore

  defp overview(w, actor, area, cmd \\ %{}) do
    AreaOverview.run(w.d, actor, Map.put(cmd, :area, area))
  end

  defp summary(groups), do: Enum.map(groups, &{&1.kind, &1.id, &1.count})

  describe "groups" do
    test "MG3 an area with sub-areas groups by sub-area, each with what is below it, and its own claims apart" do
      w = setup()
      claims(w, "facade", "facades", 2)
      claim(w, "window", "windows", state: :suspect)
      claim(w, "general", "building-solutions")
      claim(w, "gone", "facades", state: :archived)
      question(w, "gap_1", "windows")
      question(w, "gap_2", "building-solutions")

      assert {:ok, o} = overview(w, "ana", "building-solutions")

      assert %{id: "building-solutions", parent: nil, owner: "role:site-manager"} = o.area
      assert o.by == :sub_area and o.has_sub_areas
      assert o.total == 4

      # an empty sub-area is a group too
      assert summary(o.groups) == [
               {:sub_area, "facades", 3},
               {:own, "building-solutions", 1},
               {:sub_area, "roofs", 0}
             ]

      assert [%{active: 2, suspect: 1, open_questions: 1}, %{open_questions: 1}, _] = o.groups
      assert o.open_questions == 2
      assert o.rest == []
    end

    test "MG3 a leaf area groups by tag, with Sin etiqueta, and a claim counts in each of its tags" do
      w = setup()
      claim(w, "a", "roofs", tags: ["flat", "waterproof"])
      claim(w, "b", "roofs", tags: ["flat"], state: :suspect)
      claim(w, "c", "roofs")

      assert {:ok, o} = overview(w, "ana", "roofs")

      assert o.by == :tag and not o.has_sub_areas
      assert o.area.parent == "building-solutions"
      assert o.total == 3

      assert summary(o.groups) == [
               {:tag, "flat", 2},
               {:untagged, nil, 1},
               {:tag, "waterproof", 1}
             ]

      assert [%{active: 1, suspect: 1, open_questions: nil} | _] = o.groups
    end

    test "MG3 an area with sub-areas can be grouped by tag, across what is below it" do
      w = setup()
      claim(w, "a", "facades", tags: ["zone-b"])
      claim(w, "b", "roofs", tags: ["zone-b"])

      assert {:ok, o} = overview(w, "ana", "building-solutions", %{by: :tag})

      assert o.by == :tag
      assert summary(o.groups) == [{:tag, "zone-b", 2}]
    end

    test "MG3 names no tag nor sub-area the member cannot see, and counts their claims as hidden" do
      w = setup()
      claim(w, "open", "facades", tags: ["public-tag"])
      claim(w, "quiet", "facades", tags: ["bid-tag"], visibility: "role:partner")
      claim(w, "bid", "secrets")

      assert {:ok, o} = overview(w, "pedro", "building-solutions")

      assert summary(o.groups) == [{:sub_area, "facades", 1}, {:sub_area, "roofs", 0}]
      assert o.total == 1
      assert o.hidden.claims == 2
      refute inspect(o) =~ "secrets"

      assert {:ok, leaf} = overview(w, "pedro", "facades", %{by: :tag})
      refute inspect(leaf) =~ "bid-tag"

      assert {:ok, %{total: 3, hidden: %{claims: 0}}} =
               overview(w, "marta", "building-solutions")
    end

    test "MG3 draws at most 12 groups, the largest, and lists the rest" do
      w = setup()
      for n <- 10..23, do: claim(w, "c#{n}", "roofs", tags: ["tag-#{n}"])
      claim(w, "more", "roofs", tags: ["tag-23"])

      assert {:ok, o} = overview(w, "ana", "roofs")

      assert length(o.groups) == 12
      assert hd(o.groups).id == "tag-23"
      assert summary(o.rest) == [{:tag, "tag-21", 1}, {:tag, "tag-22", 1}]
    end

    test "MG3 an area the member cannot see does not exist for them" do
      w = setup()

      assert {:error, %{code: :not_found}} = overview(w, "pedro", "partners")
      assert {:error, %{code: :not_found}} = overview(w, "ana", "nowhere")
    end
  end

  describe "lines and bundles" do
    test "MG3 draws a line between two groups only above 40 links, both directions together" do
      w = setup()
      facades = claims(w, "facade", "facades", 41)
      roofs = claims(w, "roof", "roofs", 2)
      claim(w, "general", "building-solutions")

      for f <- Enum.take(facades, 40), do: link(w, f, hd(roofs))
      for f <- Enum.take(facades, 40), do: link(w, f, "general")

      assert {:ok, %{group_links: []}} = overview(w, "ana", "building-solutions")

      link(w, List.last(roofs), hd(facades))

      assert {:ok, %{group_links: [line]}} = overview(w, "ana", "building-solutions")

      assert %{
               from: %{kind: :sub_area, id: "facades"},
               to: %{kind: :sub_area, id: "roofs"},
               count: 41
             } = line
    end

    test "MG3 draws the lines between tags of a leaf area above 40 links" do
      w = setup()
      flat = claims(w, "flat", "roofs", 41, tags: ["flat"])
      claim(w, "slope", "roofs", tags: ["slope"])
      for f <- flat, do: link(w, f, "slope")

      assert {:ok, %{group_links: [%{from: %{id: "flat"}, to: %{id: "slope"}, count: 41}]}} =
               overview(w, "ana", "roofs")
    end

    test "MG3 bundles the links to each other area, with the count of each group" do
      w = setup()
      claim(w, "norm", "regulations")
      claim(w, "plan", "projects")
      claim(w, "a", "roofs", tags: ["flat", "waterproof"])
      claim(w, "b", "roofs")

      link(w, "a", "norm")
      link(w, "b", "norm")
      link(w, "plan", "b")

      assert {:ok, o} = overview(w, "ana", "roofs")

      # the totals count each link once, whatever the tags of its claim
      assert o.bundles == [
               %{
                 to_area: "regulations",
                 count: 2,
                 by_group: %{
                   {:tag, "flat"} => 1,
                   {:tag, "waterproof"} => 1,
                   {:untagged, nil} => 1
                 }
               },
               %{to_area: "projects", count: 1, by_group: %{{:untagged, nil} => 1}}
             ]
    end

    test "MG3 names another area by its highest area outside this one" do
      w = setup()
      claim(w, "roof", "roofs")
      claim(w, "window", "windows")
      claim(w, "facade", "facades")
      claim(w, "general", "building-solutions")
      link(w, "roof", "window")
      link(w, "roof", "facade")
      link(w, "roof", "general")

      assert {:ok, o} = overview(w, "ana", "roofs")

      # windows folds into facades, its sibling; the parent keeps its own name
      assert Enum.map(o.bundles, &{&1.to_area, &1.count}) == [
               {"facades", 2},
               {"building-solutions", 1}
             ]

      # the sub-areas of a group have no line to themselves
      assert {:ok, %{bundles: [], group_links: []}} = overview(w, "ana", "building-solutions")
    end

    test "MG3 an area the member cannot see is never named: its links count as hidden" do
      w = setup()
      claim(w, "roof", "roofs")
      claim(w, "facade", "facades")
      claim(w, "partner-news", "partners")
      claim(w, "bid", "secrets")
      claim(w, "quiet", "regulations", visibility: "role:partner")

      link(w, "partner-news", "roof")
      link(w, "roof", "quiet")
      link(w, "bid", "facade")

      assert {:ok, o} = overview(w, "pedro", "building-solutions")

      assert o.bundles == []
      assert o.hidden.links == 3
      refute inspect(o) =~ "partners"
      refute inspect(o) =~ "secrets"
    end
  end

  describe "claim by claim" do
    test "MG3 draws 60 claims or fewer one by one, not 61" do
      w = setup()
      claims(w, "flat", "roofs", 60, tags: ["flat"])
      claim(w, "slope", "roofs", tags: ["slope"])

      assert {:ok, %{claims: nil, groups: [flat, slope]}} = overview(w, "ana", "roofs")
      assert flat.one_by_one and slope.one_by_one

      assert {:ok, %{claims: drawn}} = overview(w, "ana", "roofs", %{open: {:tag, "flat"}})
      assert length(drawn) == 60

      assert %{id: "flat-1", text: "Text of flat-1", state: :active, area: "roofs"} = hd(drawn)

      claim(w, "flat-61", "roofs", tags: ["flat"])
      assert {:ok, %{claims: nil}} = overview(w, "ana", "roofs", %{open: {:tag, "flat"}})
    end

    test "MG3 an area with 60 claims or fewer is drawn claim by claim" do
      w = setup()
      claim(w, "a", "roofs", tags: ["flat"])
      claim(w, "quiet", "roofs", visibility: "role:partner")

      assert {:ok, %{claims: [%{id: "a"}]}} = overview(w, "pedro", "roofs")
    end

    test "MG3 a group that is not there cannot be opened" do
      w = setup()
      claim(w, "a", "roofs", tags: ["flat"])

      assert {:error, %{code: :not_found}} = overview(w, "ana", "roofs", %{open: {:tag, "x"}})
    end
  end

  test "MG3 an area with sub-areas shows them, however few claims it has" do
    w = setup()
    claim(w, "a", "facades")

    d = %{w.d | claims: SpyClaimStore}

    assert {:ok, %{claims: nil, groups: [_ | _]}} =
             AreaOverview.run(d, "ana", %{area: "building-solutions"})

    assert SpyClaimStore.loaded() == []
  end

  test "MG12 loads no claim whole for an area too large to draw claim by claim" do
    w = setup()
    claims(w, "roof", "roofs", 61, tags: ["flat"])

    d = %{w.d | claims: SpyClaimStore}
    assert {:ok, %{total: 61}} = AreaOverview.run(d, "ana", %{area: "roofs"})
    assert SpyClaimStore.loaded() == []
  end
end
