defmodule Tejente.Knowledge.IngestClientLinksTest do
  @moduledoc """
  A `pre_extracted` ingest may bring its own links (L10, IN17): each claim names the claims it
  relies on, by position in the same call or by the id of a claim of the network. They pass the
  same checks as the suggested ones and need no model.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Test.InMemory.{OMap, ScriptedLlm}

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @anchors "The wool is fixed with stainless steel anchors."
  @fee "The partners' fee for the Benimaclet project is 12 000 euros."
  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."

  defp pre(text, links \\ []) do
    %{text: text, excerpt: text, excerpt_fingerprint: TargetKind.fingerprint(text)}
    |> then(&if(links == [], do: &1, else: Map.put(&1, :links, links)))
  end

  defp ingest(w, claims) do
    {:ok, r} =
      Ingest.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        mode: :pre_extracted,
        source: %{location: "local://notes"},
        claims: claims
      })

    r
  end

  defp run_imports(w), do: {:ok, _} = RunImports.run(w.d)
  defp job(w, id), do: OMap.get(db(w).imports, id)

  defp imported(w, job_id, texts \\ [@wool, @anchors]) do
    for t <- texts,
        do: Enum.find(OMap.values(db(w).claims), &(&1.text == t and &1.import.job == job_id)).id
  end

  defp approve(w, ids) do
    {:ok, %{results: results}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: ids, action: :approve})

    assert Enum.all?(results, & &1.ok), inspect(results)
  end

  describe "pre_extracted brings its links (L10)" do
    test "IN17 a link by position becomes an edge when both claims are approved, with no model" do
      w = setup()
      ScriptedLlm.respond(w.env, fn _ -> raise "no model for a pre_extracted import" end)

      r = ingest(w, [pre(@wool), pre(@anchors, [%{to: 0, type: :uses, reason: "Fixes it."}])])
      run_imports(w)
      [wool, anchors] = imported(w, r.job_id)

      assert [%{type: :uses, reason: "Fixes it."}] = job(w, r.job_id).links
      assert ScriptedLlm.calls(w.env) == []

      approve(w, [wool, anchors])
      assert %{from: anchors, to: wool, type: :uses} in db(w).edges
    end

    test "IN17 a link by id to a claim of the network waits as a pending link and is created on approval" do
      w = setup()
      norm = active_claim(w, area: "regulations", text: @zone_b)

      r = ingest(w, [pre(@wool, [%{to: norm, type: :depends_on}])])
      run_imports(w)
      [wool] = imported(w, r.job_id, [@wool])

      assert [%{to: ^norm, type: :depends_on}] = claim(w, wool).pending_links
      approve(w, [wool])
      assert %{from: wool, to: norm, type: :depends_on} in db(w).edges
    end

    test "IN17 a link to a claim that is dropped as a duplicate is counted, not kept" do
      w = setup()
      existing = active_claim(w, area: "projects", text: @wool)
      assert existing

      r = ingest(w, [pre(@wool), pre(@anchors, [%{to: 0, type: :uses}])])
      run_imports(w)

      assert job(w, r.job_id).links in [nil, []]
      assert job(w, r.job_id).counts.links_dropped == 1
    end

    test "IN17 a link that points nowhere is refused before anything is queued" do
      w = setup()
      hidden = active_claim(w, area: "regulations", text: @fee, visibility: "role:employee")

      cases = [
        {[pre(@wool, [%{to: 5, type: :uses}])], :invalid_link},
        {[pre(@wool, [%{to: 0, type: :uses}])], :invalid_link},
        {[pre(@wool, [%{to: 1, type: :translates}]), pre(@anchors)], :invalid_link},
        {[pre(@wool, [%{to: "claim_404", type: :uses}])], :link_not_found},
        {[pre(@wool, [%{to: hidden, type: :uses}])], :link_not_found},
        {[
           pre(@wool, for(i <- 1..4, do: %{to: i, type: :uses}))
           | for(_ <- 1..4, do: pre(@anchors))
         ], :invalid_link}
      ]

      for {claims, code} <- cases do
        assert %{status: :rejected, violations: violations} = ingest(w, claims)
        assert code in Enum.map(violations, & &1.code), inspect({code, violations})
      end
    end
  end
end
