defmodule Tejente.Knowledge.GetClaimTest do
  # WB8: one claim for its own page, with the visibility of search.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Search.Application.GetClaim

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."

  test "WB8 returns a visible claim with its state, owner, source and expiry" do
    w = setup()
    id = active_claim(w, area: "building-solutions", text: @wool)

    assert {:ok,
            %{
              id: ^id,
              text: @wool,
              state: :active,
              owner: "role:site-manager",
              area: "building-solutions",
              notice: nil
            } = claim} =
             GetClaim.run(w.d, "pedro", %{id: id})

    assert claim.source.location == "drive://minutes/2026-12-04.pdf"
  end

  test "WB8 a claim the actor cannot see does not exist, and neither does an unknown id" do
    w = setup()
    id = active_claim(w, area: "building-solutions", text: @wool, visibility: "role:partner")

    assert {:error, %{code: :not_found}} = GetClaim.run(w.d, "pedro", %{id: id})
    assert {:ok, %{id: ^id}} = GetClaim.run(w.d, "marta", %{id: id})
    assert {:error, %{code: :not_found}} = GetClaim.run(w.d, "marta", %{id: "claim_nope"})
  end

  test "WB8 a pointer carries the agent instruction to read its locator" do
    w = setup()

    {:ok, %{claim_id: id}} =
      Tejente.Knowledge.Test.LegacyPointer.propose(w.d, "marta", %{
        request_id: req(),
        type: :pointer,
        area: "projects",
        text: "El stock del item 42 está en el ERP.",
        pointer: %{system: "sap", locator: "stock/item-42"},
        source: %{location: "sap://stock/item-42", excerpt: "Item 42 stock"}
      })

    assert {:ok, claim} = GetClaim.run(w.d, "pedro", %{id: id})
    assert claim.type == :pointer
    assert claim.instruction =~ "Read stock/item-42 in sap"
  end
end
