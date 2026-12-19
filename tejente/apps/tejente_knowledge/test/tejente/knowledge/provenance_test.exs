defmodule Tejente.Knowledge.ProvenanceTest do
  # AC1 (redesign F5): every event and every question says how it was done: with an agent key (`via`,
  # `via_id`), from a screen by a person (`human`), or neither (the system, and what was written before).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Test.InMemory.UsageLog

  defp with_caller(%{d: d} = w, caller), do: %{w | d: %{d | scope: %{d.scope | caller: caller}}}

  defp agent(w),
    do: with_caller(w, %{actor: "pedro", api_key_id: "key_1", api_key_name: "Claude laptop"})

  defp person(w), do: with_caller(w, %{actor: "pedro"})
  defp system(w), do: with_caller(w, %{actor: "system"})

  # One claim published at once and one that waits for review: different kinds of event come out.
  defp propose(w) do
    {:ok, _} =
      Propose.run(w.d, "pedro", cmd(area: "projects", text: "Anchors are stainless steel."))

    {:ok, _} = Propose.run(w.d, "pedro", cmd(area: "building-solutions", text: "Wool is 8 cm."))
    db(w).events
  end

  test "AC1 an agent's events carry the name and the id of its key" do
    events = propose(agent(setup()))

    assert length(events) >= 2
    assert Enum.all?(events, &(&1.data[:via] == "Claude laptop" and &1.data[:via_id] == "key_1"))
    refute Enum.any?(events, &Map.has_key?(&1.data, :human))
  end

  test "AC1 a person acting from a screen leaves the mark human and no key" do
    events = propose(person(setup()))

    assert Enum.all?(events, &(&1.data[:human] == true))
    refute Enum.any?(events, &Map.has_key?(&1.data, :via))
    refute Enum.any?(events, &Map.has_key?(&1.data, :via_id))
  end

  test "AC1 the system and a call with no caller leave neither" do
    for w <- [system(setup()), setup()] do
      events = propose(w)

      refute Enum.any?(events, &Map.has_key?(&1.data, :via))
      refute Enum.any?(events, &Map.has_key?(&1.data, :human))
    end
  end

  test "AC1 an event that already says its key keeps what it said" do
    w = agent(setup())
    {:ok, _} = Propose.run(w.d, "pedro", cmd(area: "building-solutions", text: "Wool is 8 cm."))

    created = Enum.find(db(w).events, &(&1.type == "ProposalCreated"))
    assert created.data.via == "Claude laptop"
    assert created.data.via_id == "key_1"
  end

  test "AC1 a question carries the key of the agent that asked, or the mark of the person" do
    claim = fn w -> active_claim(w, area: "projects", text: "Wool is 8 cm in zone B.") end

    w = agent(setup())
    claim.(w)
    {:ok, _} = Search.run(w.d, "pedro", %{question: "How thick is the wool in zone B?"})
    assert [%{via: "Claude laptop", via_id: "key_1"} = entry] = UsageLog.entries(w.d.scope)
    refute Map.has_key?(entry, :human)

    w = person(setup())
    claim.(w)
    {:ok, _} = Search.run(w.d, "pedro", %{question: "How thick is the wool in zone B?"})
    assert [%{human: true} = entry] = UsageLog.entries(w.d.scope)
    refute Map.has_key?(entry, :via)

    w = setup()
    claim.(w)
    {:ok, _} = Search.run(w.d, "pedro", %{question: "How thick is the wool in zone B?"})
    assert [entry] = UsageLog.entries(w.d.scope)
    refute Map.has_key?(entry, :via)
    refute Map.has_key?(entry, :human)
  end
end
