defmodule Tejente.Knowledge.ListClaimsTest do
  # LC1–LC2 (ADR-042): enumerate the claims of the network to audit or clean an area.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Search.Application.ListClaims

  defp ids(result), do: Enum.map(result.claims, & &1.id)

  test "LC1 lists the active claims of an area in the order they were written" do
    w = setup()
    a = active_claim(w, area: "projects", text: "Test note one.", tags: ["test"])
    b = active_claim(w, area: "projects", text: "The bid closes on Friday.")
    _other = active_claim(w, area: "building-solutions", text: "Zone B uses mineral wool.")

    assert {:ok, %{claims: [first, second], total: 2, next_cursor: nil}} =
             ListClaims.run(w.d, "pedro", %{area: "projects"})

    assert %{
             id: ^a,
             text: "Test note one.",
             state: :active,
             type: :fact,
             area: "projects",
             owner: "role:partner",
             author: "marta",
             tags: ["test"],
             version: 1
           } = first

    assert first.source.location == "drive://minutes/2026-12-04.pdf"
    assert second.id == b
    assert second.tags == []
  end

  test "LC1 without an area lists every claim the actor can see, and no hidden one" do
    w = setup()
    a = active_claim(w, area: "projects", text: "Open fact.")
    s = active_claim(w, area: "projects", text: "Partner fact.", visibility: "role:partner")

    assert {:ok, %{total: 1} = seen} = ListClaims.run(w.d, "pedro", %{})
    assert ids(seen) == [a]

    assert {:ok, %{total: 2} = all} = ListClaims.run(w.d, "marta", %{})
    assert ids(all) == [a, s]
  end

  test "LC1 filters by tag, claim type, state and date" do
    w = setup()
    a = active_claim(w, area: "projects", text: "Tagged.", tags: ["test"])
    r = active_claim(w, area: "projects", text: "Always sign the minutes.", claim_type: :rule)
    gone = active_claim(w, area: "projects", text: "Old fact.")

    {:ok, _} =
      Decide.run(w.d, "marta", %{
        request_id: req(),
        ids: [gone],
        action: :archive,
        reason: "Outdated"
      })

    list = fn cmd ->
      {:ok, result} = ListClaims.run(w.d, "marta", cmd)
      ids(result)
    end

    assert list.(%{}) == [a, r]
    assert list.(%{tag: "test"}) == [a]
    assert list.(%{claim_type: :rule}) == [r]
    assert list.(%{states: [:archived]}) == [gone]
    assert list.(%{states: [:active, :archived]}) == [a, r, gone]

    at = claim(w, a).valid_from
    assert list.(%{from: at, until: claim(w, r).valid_from}) == [a, r]
    assert list.(%{from: DateTime.add(at, 1, :day)}) == []
    assert list.(%{until: DateTime.add(at, -1, :day)}) == []
  end

  test "LC3 keeps the claims whose text or tags contain every keyword" do
    w = setup()
    a = active_claim(w, area: "projects", text: "La petición de prueba caduca en marzo.")
    b = active_claim(w, area: "projects", text: "Nota real sobre la obra.", tags: ["prueba"])
    _c = active_claim(w, area: "projects", text: "El año fiscal empieza en enero.")

    list = fn keywords ->
      {:ok, result} = ListClaims.run(w.d, "marta", %{keywords: keywords})
      ids(result)
    end

    assert list.(["prueba"]) == [a, b]
    # Case and accents do not matter, and a part of a word is enough.
    assert list.(["PETICION", "prue"]) == [a]
    assert list.(["prueba", "obra"]) == [b]
    assert list.(["prueba", "enero"]) == []
    # The ñ is a letter of its own.
    assert list.(["ano"]) == []
    # Nothing to look for is no filter.
    assert length(list.([])) == 3
    assert length(list.([" "])) == 3
  end

  test "LC1 proposals are not listed: they are in the review queue" do
    w = setup()

    {:ok, %{status: :queued}} =
      Propose.run(w.d, "pedro", cmd(area: "building-solutions", text: "Waiting for review."))

    assert {:ok, %{claims: [], total: 0}} = ListClaims.run(w.d, "ana", %{})

    assert {:error, %{code: :invalid_input}} =
             ListClaims.run(w.d, "ana", %{states: [:proposed]})
  end

  test "LC2 pages with a cursor until there is no more" do
    w = setup()
    all = for n <- 1..5, do: active_claim(w, area: "projects", text: "Fact #{n}.")

    assert {:ok, %{total: 5, next_cursor: c1} = p1} = ListClaims.run(w.d, "marta", %{limit: 2})
    assert {:ok, %{next_cursor: c2} = p2} = ListClaims.run(w.d, "marta", %{limit: 2, cursor: c1})
    assert {:ok, %{next_cursor: nil} = p3} = ListClaims.run(w.d, "marta", %{limit: 2, cursor: c2})
    assert ids(p1) ++ ids(p2) ++ ids(p3) == all
  end

  test "LC2 a claim that left the filter between pages does not break the cursor" do
    w = setup()
    [a, b, c] = for n <- 1..3, do: active_claim(w, area: "projects", text: "Fact #{n}.")
    {:ok, %{next_cursor: ^a}} = ListClaims.run(w.d, "marta", %{limit: 1})

    {:ok, _} =
      Decide.run(w.d, "marta", %{
        request_id: req(),
        ids: [a],
        action: :archive,
        reason: "Outdated"
      })

    assert {:ok, result} = ListClaims.run(w.d, "marta", %{cursor: a})
    assert ids(result) == [b, c]
  end

  test "PG1 PG2 list_claims takes up to 100, 20 by default, and walks them all" do
    w = setup()
    all = for n <- 1..101, do: active_claim(w, area: "projects", text: "Fact number #{n}.")

    assert {:ok, %{claims: page}} = ListClaims.run(w.d, "marta", %{})
    assert length(page) == 20

    assert {:ok, %{total: 101, next_cursor: cursor} = first} =
             ListClaims.run(w.d, "marta", %{limit: 100})

    assert {:ok, %{next_cursor: nil} = rest} =
             ListClaims.run(w.d, "marta", %{limit: 100, cursor: cursor})

    assert length(ids(first)) == 100
    assert ids(first) ++ ids(rest) == all

    for bad <- [0, 101] do
      assert {:error, %{code: :invalid_limit, message: "limit must be between 1 and 100"}} =
               ListClaims.run(w.d, "marta", %{limit: bad})
    end
  end

  test "LC2 checks the limit, the cursor and the area" do
    w = setup()
    s = active_claim(w, area: "projects", text: "Partner fact.", visibility: "role:partner")

    assert {:error, %{code: :invalid_limit}} = ListClaims.run(w.d, "marta", %{limit: 0})
    assert {:error, %{code: :invalid_limit}} = ListClaims.run(w.d, "marta", %{limit: 101})
    assert {:error, %{code: :invalid_cursor}} = ListClaims.run(w.d, "marta", %{cursor: "nope"})
    # A hidden claim is not a cursor either: it does not exist for this actor.
    assert {:error, %{code: :invalid_cursor}} = ListClaims.run(w.d, "pedro", %{cursor: s})
    assert {:error, %{code: :not_found}} = ListClaims.run(w.d, "marta", %{area: "nope"})
  end
end
