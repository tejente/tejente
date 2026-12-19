defmodule Tejente.Knowledge.TopClaimsTest do
  # MG4: the most used claims of a group (the map of the web).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.AreaWorld

  alias Tejente.Knowledge.Search.Application.TopClaims
  alias Tejente.Knowledge.Test.SpyClaimStore

  defp top(w, actor, area, cmd \\ %{}), do: TopClaims.run(w.d, actor, Map.put(cmd, :area, area))

  # `count` claims of projects that depend on `target`.
  defp used(w, target, count, fields \\ []) do
    for id <- claims(w, "#{target}-use", "projects", count, fields), do: link(w, id, target)
  end

  test "MG4 ranks up to 10 claims of a group by how many depend on them, with their strip" do
    w = setup()
    claims(w, "roof", "roofs", 12, tags: ["flat"])
    claim(w, "other", "roofs", tags: ["slope"])
    used(w, "roof-7", 3)
    used(w, "roof-3", 2)
    used(w, "other", 5)

    assert {:ok, t} = top(w, "ana", "roofs", %{group: {:tag, "flat"}})

    assert t.total == 12
    assert length(t.claims) == 10

    assert Enum.map(Enum.take(t.claims, 3), &{&1.id, &1.dependents}) ==
             [{"roof-7", 3}, {"roof-3", 2}, {"roof-1", 0}]

    assert %{
             text: "Text of roof-7",
             type: :fact,
             state: :active,
             owner: "role:technical-architect",
             area: "roofs",
             source: _,
             version: 1
           } = hd(t.claims)

    assert {:ok, %{claims: [%{id: "roof-7"}, %{id: "roof-3"}]}} =
             top(w, "ana", "roofs", %{group: {:tag, "flat"}, limit: 2})
  end

  test "MG4 ranks a sub-area with what is below it, and the whole area without a group" do
    w = setup()
    claim(w, "facade", "facades")
    claim(w, "window", "windows")
    claim(w, "general", "building-solutions")
    used(w, "window", 1)
    used(w, "general", 2)

    assert {:ok, %{claims: [%{id: "window"}, %{id: "facade"}], total: 2}} =
             top(w, "ana", "building-solutions", %{group: {:sub_area, "facades"}})

    assert {:ok, %{claims: [%{id: "general"}], total: 1}} =
             top(w, "ana", "building-solutions", %{group: {:own, "building-solutions"}})

    assert {:ok, %{claims: [%{id: "general"} | _], total: 3}} =
             top(w, "ana", "building-solutions")
  end

  test "MG4 ranks the claims without a tag" do
    w = setup()
    claim(w, "tagged", "roofs", tags: ["flat"])
    claim(w, "bare", "roofs")

    assert {:ok, %{claims: [%{id: "bare"}], total: 1}} =
             top(w, "ana", "roofs", %{group: {:untagged, nil}})
  end

  test "MG4 counts what needs attention: suspect claims and, for a sub-area, open questions" do
    w = setup()
    claim(w, "a", "windows", state: :suspect)
    claim(w, "b", "facades", tags: ["flat"])
    claim(w, "gone", "facades", state: :archived)
    question(w, "gap_1", "windows")

    assert {:ok, %{total: 2, suspect: 1, open_questions: 1}} =
             top(w, "ana", "building-solutions", %{group: {:sub_area, "facades"}})

    # a question has no tags, so a tag group cannot say which are its own
    assert {:ok, %{suspect: 0, open_questions: nil}} =
             top(w, "ana", "facades", %{group: {:tag, "flat"}})
  end

  test "MG4 leaves out what the member cannot see, in the claims and in who depends on them" do
    w = setup()
    claim(w, "a", "roofs")
    claim(w, "b", "roofs")
    claim(w, "quiet", "roofs", visibility: "role:partner")
    used(w, "a", 2, visibility: "role:partner")
    used(w, "b", 1)

    assert {:ok, %{claims: [%{id: "b", dependents: 1}, %{id: "a", dependents: 0}], total: 2}} =
             top(w, "pedro", "roofs")
  end

  test "MG4 refuses an area or group the member cannot see, and a limit over 10" do
    w = setup()

    assert {:error, %{code: :not_found}} = top(w, "pedro", "partners")

    assert {:error, %{code: :not_found}} =
             top(w, "pedro", "building-solutions", %{group: {:sub_area, "secrets"}})

    assert {:error, %{code: :not_found}} =
             top(w, "ana", "building-solutions", %{group: {:sub_area, "regulations"}})

    assert {:error, %{code: :invalid_input}} = top(w, "ana", "roofs", %{limit: 11})
  end

  test "MG12 loads only the claims it shows" do
    w = setup()
    claims(w, "roof", "roofs", 30)

    d = %{w.d | claims: SpyClaimStore}
    assert {:ok, %{claims: shown}} = TopClaims.run(d, "ana", %{area: "roofs"})
    assert SpyClaimStore.loaded() == Enum.map(shown, & &1.id)
  end
end
