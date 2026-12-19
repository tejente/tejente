defmodule Tejente.Knowledge.DecideBatchTest do
  # DQ4: a batch approval takes only new claims nothing depends on.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}

  @wool "Ventilated facade uses 8 cm mineral wool in zone B."
  @anchors "Anchors are stainless steel A4."

  defp propose(w, fields) do
    {:ok, r} =
      Propose.run(w.d, "pedro", cmd(Keyword.put_new(fields, :area, "building-solutions")))

    r.claim_id
  end

  defp approve(w, ids, extra \\ %{}),
    do: Decide.run(w.d, "ana", Map.merge(%{request_id: req(), ids: ids, action: :approve}, extra))

  test "DQ4 approves several new claims at once" do
    w = setup()
    ids = [propose(w, text: @wool), propose(w, text: @anchors)]

    assert {:ok, %{results: [%{ok: true}, %{ok: true}]}} = approve(w, ids)
  end

  test "DQ4 refuses the whole batch when one is a change, and nothing is applied" do
    w = setup()
    wool = active_claim(w, area: "building-solutions", text: @wool)
    change = propose(w, type: :change, about: wool, text: "Zone B facades use 12 cm of wool.")
    new = propose(w, text: @anchors)

    assert {:error, %{code: :invalid_input, message: message}} = approve(w, [new, change])
    assert message =~ change
    refute message =~ new
    assert claim(w, new).state == :proposed
    assert claim(w, change).state == :proposed
  end

  test "DQ4 refuses a batch with a dispute in it" do
    w = setup()
    wool = active_claim(w, area: "building-solutions", text: @wool)

    {:ok, %{dispute_id: dispute}} =
      Tejente.Knowledge.Disputes.Application.Dispute.run(w.d, "pedro", %{
        request_id: req(),
        id: wool,
        type: :doubtful,
        reason: "The supplier changed."
      })

    new = propose(w, text: @anchors)

    assert {:error, %{code: :invalid_input}} = approve(w, [new, dispute])
    assert claim(w, new).state == :proposed
  end

  test "DQ4 one id is never a batch, and excluded ids do not count" do
    w = setup()
    wool = active_claim(w, area: "building-solutions", text: @wool)
    change = propose(w, type: :change, about: wool, text: "Zone B facades use 12 cm of wool.")
    new = propose(w, text: @anchors)

    assert {:ok, %{results: [%{ok: true}]}} = approve(w, [new, change], %{except: [change]})
    assert {:ok, %{results: [%{ok: true}]}} = approve(w, [change])
  end

  test "DQ4 an id that cannot be approved anyway keeps its own error" do
    w = setup()
    active = active_claim(w, area: "building-solutions", text: @wool)
    new = propose(w, text: @anchors)

    assert {:ok, %{results: results}} = approve(w, [new, active, "claim_missing"])
    assert Enum.map(results, & &1.ok) == [true, false, false]
  end
end
