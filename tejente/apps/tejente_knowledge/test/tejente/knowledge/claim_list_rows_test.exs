defmodule Tejente.Knowledge.ClaimListRowsTest do
  # PF31, PF32 (SPRINT-162): the list reads light rows, and loads whole only the claims of its page.
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Tejente.Knowledge.Test.Fixture, only: [active_claim: 2]

  alias Tejente.Knowledge.Claims.Domain.ClaimRow
  alias Tejente.Knowledge.Search.Application.{GetClaim, ListClaims}
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Test.ClaimListWorld, as: World
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.ClaimStore
  alias Tejente.Knowledge.Test.SpyClaimStore

  # The claim store with something done between the read of the rows and that of the page.
  defmodule Changing do
    @moduledoc false
    def between(change), do: Process.put(__MODULE__, change)

    def list_rows(r, filter) do
      rows = ClaimStore.list_rows(r, filter)
      Process.get(__MODULE__).()
      rows
    end

    defdelegate get_many(r, ids), to: ClaimStore
  end

  defp world, do: Fixture.setup(areas: World.areas(), actors: World.actors(), now: World.now())

  defp save(w, claims),
    do: Helpers.write(%{d: w.d}, fn tx -> Enum.each(claims, &(:ok = w.d.claims.save(tx, &1))) end)

  property "PF31 who may see a row is who may see its claim" do
    w = World.build(world())
    actors = for id <- World.members(), do: Context.resolve!(w.d, id)

    check all(
            area <- member_of(["open", "pub", "restricted", "tech", "sub", "gone"]),
            visibility <-
              member_of([
                "public",
                "internal",
                "role:partner",
                "role:site-manager",
                "role:technical-architect",
                "role:nobody"
              ]),
            actor <- member_of(actors),
            words? <- boolean()
          ) do
      claim = Helpers.claim("claim_x", area: area, visibility: visibility)

      assert Context.can_see?(w.d, actor, ClaimRow.of(claim, words?)) ==
               Context.can_see?(w.d, actor, claim)
    end
  end

  test "PF31 what a row does not hold raises instead of reading as empty" do
    row = ClaimRow.of(Helpers.claim("claim_1"), false)

    assert_raise KeyError, fn -> Map.fetch!(row, :owner) end
    assert_raise KeyError, fn -> row.source.location end
    assert_raise Protocol.UndefinedError, fn -> Enum.join([row.text], "\n") end
    assert_raise FunctionClauseError, fn -> String.normalize(row.text, :nfd) end
  end

  test "PF32 a page of 20 loads at most 20 whole claims, in every order and with keywords" do
    w = world()
    save(w, for(n <- 101..200, do: Helpers.claim("claim_#{n}", area: "open")))
    d = %{w.d | claims: SpyClaimStore}

    for cmd <- [
          %{},
          %{sort: :recent},
          %{sort: :expiry},
          %{sort: :used},
          %{sort: :text},
          %{keywords: ["text"], search_source: true}
        ] do
      Process.delete(SpyClaimStore)
      assert {:ok, %{claims: page, total: 100}} = ListClaims.run(d, "marta", cmd)
      assert length(page) == 20
      assert SpyClaimStore.loaded() == Enum.map(page, & &1.id), inspect(cmd)
    end
  end

  test "PF31 who reads no area gets nothing, never everything, also with a cursor" do
    w = Fixture.setup()
    id = active_claim(w, area: "projects", text: "Internal fact.")
    d = %{w.d | claims: SpyClaimStore}

    assert Context.readable_areas(d, Context.resolve!(d, "agent:prices")) == []

    assert {:ok, %{claims: [], total: 0, next_cursor: nil}} =
             ListClaims.run(d, "agent:prices", %{})

    assert {:error, %{code: :invalid_cursor}} = ListClaims.run(d, "agent:prices", %{cursor: id})
    assert SpyClaimStore.loaded() == []
  end

  test "PF32 a claim hidden, moved or gone between the two reads is left out of the page" do
    w = world()
    claims = for n <- 1..3, do: Helpers.claim("claim_#{n}", area: "open")
    [first, second, third] = claims
    save(w, claims)
    d = %{w.d | claims: Changing}
    listed = fn result -> Enum.map(result.claims, & &1.id) end

    # hidden from pedro: what it says now is not shown to him
    Changing.between(fn ->
      save(w, [%{second | visibility: "role:partner", text: "Now secret."}])
    end)

    assert {:ok, %{total: 3, next_cursor: nil} = result} = ListClaims.run(d, "pedro", %{})
    assert listed.(result) == ["claim_1", "claim_3"]

    # moved out of the area asked, and gone
    save(w, claims)

    Changing.between(fn ->
      save(w, [%{first | area: "pub"}])

      Tejente.Knowledge.Test.InMemory.Env.update(w.env, fn state ->
        update_in(state, [:networks, "acme", :db, :claims], fn claims ->
          Tejente.Knowledge.Test.InMemory.OMap.delete(claims, third.id)
        end)
      end)
    end)

    assert {:ok, result} = ListClaims.run(d, "pedro", %{area: "open"})
    assert listed.(result) == ["claim_2"]
  end

  test "PF32 get_claim loads the claim and the proposals about it, no other proposal" do
    w = world()

    save(w, [
      Helpers.claim("claim_1", area: "open"),
      Helpers.claim("claim_2", area: "open", state: :proposed, about: "claim_1", kind: :change),
      Helpers.claim("claim_3", area: "open", state: :proposed, about: "claim_9", kind: :change),
      Helpers.claim("claim_4", area: "open", state: :proposed)
    ])

    assert {:ok, %{pending: [%{id: "claim_2"}]}} =
             GetClaim.run(%{w.d | claims: SpyClaimStore}, "marta", %{id: "claim_1"})

    assert SpyClaimStore.loaded() -- ["claim_1"] == ["claim_2"]
  end
end
