defmodule Tejente.Knowledge.EventViaTest do
  # DQ2: the events that queue something for review say which agent key brought it.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Ingest.Application.Ingest

  defp as_agent(%{d: d} = w) do
    caller = %{actor: "pedro", api_key_id: "key_1", api_key_name: "Claude laptop"}
    %{w | d: %{d | scope: %{d.scope | caller: caller}}}
  end

  defp data(w, type), do: Enum.find(db(w).events, &(&1.type == type)).data

  defp propose(w) do
    fields = cmd(area: "building-solutions", text: "Anchors are stainless steel A4.")
    {:ok, r} = Propose.run(w.d, "pedro", fields)
    r
  end

  test "DQ2 a proposal made by an agent carries the name of its key" do
    w = as_agent(setup())
    propose(w)

    assert data(w, "ProposalCreated").via == "Claude laptop"
  end

  test "DQ2 a proposal made by a person carries none" do
    w = setup()
    propose(w)

    refute Map.has_key?(data(w, "ProposalCreated"), :via)
  end

  test "DQ2 a dispute and an import carry it too" do
    w = setup()
    claim = active_claim(w, area: "building-solutions", text: "Facades use 8 cm of wool.")
    w = as_agent(w)

    {:ok, _} =
      Dispute.run(w.d, "pedro", %{request_id: req(), id: claim, type: :doubtful, reason: "Old."})

    {:ok, _} =
      Ingest.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        mode: :pre_extracted,
        source: %{location: "local://notes"},
        claims: [
          %{
            text: "Anchors are stainless steel A4.",
            excerpt: "Anchors are stainless steel A4.",
            excerpt_fingerprint:
              Tejente.Knowledge.Shared.Domain.TargetKind.fingerprint(
                "Anchors are stainless steel A4."
              )
          }
        ]
      })

    assert data(w, "DisputeOpened").via == "Claude laptop"
    assert data(w, "ImportStarted").via == "Claude laptop"
  end
end
