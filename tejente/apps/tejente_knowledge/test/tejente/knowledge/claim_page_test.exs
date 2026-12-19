defmodule Tejente.Knowledge.ClaimPageTest do
  # VF1: what the claim's own page reads.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.History.Application.History
  alias Tejente.Knowledge.Search.Application.{ClaimUsage, GetClaim, Search}

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @area "building-solutions"

  defp get(w, actor, id) do
    {:ok, claim} = GetClaim.run(w.d, actor, %{id: id})
    claim
  end

  defp as_agent(%{d: d} = w) do
    caller = %{actor: "pedro", api_key_id: "key_1", api_key_name: "Claude laptop"}
    %{w | d: %{d | scope: %{d.scope | caller: caller}}}
  end

  defp change(w, id, text) do
    {:ok, r} =
      Propose.run(w.d, "pedro", cmd(area: @area, type: :change, about: id, text: text))

    r.claim_id
  end

  test "VF1 a claim says which changes are proposed about it, and when a dispute escalates" do
    w = setup()
    id = active_claim(w, area: @area, text: @wool)
    assert get(w, "pedro", id).pending == []

    proposal = change(w, id, "Ventilated facades use 12 cm of mineral wool.")

    assert [%{id: ^proposal, kind: :change, text: text, author: "pedro"}] =
             get(w, "pedro", id).pending

    assert text =~ "12 cm"
    assert get(w, "pedro", id).escalation_days == 14
  end

  test "VF1 an agent's proposal says so in the history" do
    w = setup()
    id = active_claim(w, area: @area, text: @wool)
    proposal = change(as_agent(w), id, "Ventilated facades use 12 cm of mineral wool.")

    {:ok, %{entries: entries}} = History.run(w.d, "pedro", %{id: proposal})
    assert Enum.find(entries, &(&1.type == "ProposalCreated")).agent == "Claude laptop"
    refute Enum.any?(entries, &Map.has_key?(&1, :data))

    {:ok, %{entries: [first | _]}} = History.run(w.d, "pedro", %{id: proposal}, %{detail: true})
    assert is_map(first.data)
  end

  test "VF1 usage counts every answer but only shows one's own questions" do
    w = setup()
    id = active_claim(w, area: @area, text: @wool)

    for {actor, question} <- [
          {"pedro", "How much mineral wool in zone B facades?"},
          {"marta", "mineral wool insulation in ventilated facade zone B?"}
        ] do
      {:ok, _} = Search.run(w.d, actor, %{question: question})
    end

    {:ok, usage} = ClaimUsage.run(w.d, "pedro", %{id: id})

    assert usage.answered == 2
    assert Enum.map(usage.mine, & &1.question) == ["How much mineral wool in zone B facades?"]
    refute inspect(usage) =~ "ventilated facade zone B?"
  end

  test "VF1 the usage of a claim one cannot see does not exist" do
    w = setup()

    id =
      active_claim(w, area: "projects", text: "Secret partner pay.", visibility: "role:partner")

    assert {:error, %{code: :not_found}} = ClaimUsage.run(w.d, "pedro", %{id: id})
  end
end
