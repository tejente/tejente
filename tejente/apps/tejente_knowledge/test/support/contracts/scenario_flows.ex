defmodule Tejente.Knowledge.Test.Contracts.ScenarioFlows do
  @moduledoc "The bodies of the contract scenarios, one function each."
  import ExUnit.Assertions
  import Tejente.Knowledge.Test.Contracts.Helpers

  alias Tejente.Knowledge.Claims.Application.{ExpireClaims, Propose}
  alias Tejente.Knowledge.Disputes.Application.{Dispute, EscalateDisputes}
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.History.Application.{History, Trace}
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Search.Application.{CheckEmbeddingModel, Explore, Search}
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Subscriptions.Application.{ListAreas, PurgeSubscriptions, Subscribe}
  alias Tejente.Knowledge.Test.Contracts.Scenario
  alias Tejente.Knowledge.Test.InMemory.ScriptedLlm

  @doc "publishes, links, searches, changes, cascades and traces"
  def publishes_links_searches(stores) do
    s = Scenario.new(stores)
    norm = Scenario.publish(s, "regulations", Scenario.norm())
    wool = Scenario.publish(s, "building", Scenario.wool())

    {:ok, _} =
      Link.run(s.d, "ana", %{request_id: req(), from: wool, to: norm, type: :depends_on})

    {:ok, _} =
      Link.run(s.d, "ana", %{
        request_id: req(),
        from: "project:benimaclet",
        to: wool,
        type: :applies
      })

    {:ok, found} = Search.run(s.d, "pedro", %{question: Scenario.wool()})
    assert found.answered
    assert %{id: ^wool, state: :active, matched_by: [:meaning, :terms]} = hd(found.results)

    Scenario.advance_days(s, 1)

    Scenario.publish(
      s,
      "regulations",
      "CTE DB-HE: maximum transmittance in zone B is 0.35.",
      type: :change,
      about: norm
    )

    assert Scenario.state_of(s, wool) == :suspect
    assert Enum.any?(Scenario.notices_for(s, "role:manager"), &(&1 =~ "needs review"))

    {:ok, traced} = Trace.run(s.d, "luis", %{id: norm})
    assert Enum.map(traced.nodes, & &1.id) == [wool, "project:benimaclet"]

    {:ok, past} = History.run(s.d, "luis", %{id: wool, at: ~U[2026-12-10 10:00:00Z]})
    assert %{id: ^wool, state: :active} = past.claim
    {:ok, norm_history} = History.run(s.d, "luis", %{id: norm})
    assert length(norm_history.entries) > 1

    assert %{ok: true} = Scenario.decide_on(s, "ana", wool, :renew)
    assert Scenario.state_of(s, wool) == :active
    assert %{ok: true} = Scenario.decide_on(s, "luis", norm, :archive, reason: "Repealed")
    assert Scenario.state_of(s, wool) == :suspect
    {:ok, again} = Search.run(s.d, "pedro", %{question: Scenario.norm()})
    refute norm in Enum.map(again.results, & &1.id)

    {:ok, areas} = ListAreas.run(s.d, "pedro", %{})
    assert Enum.find(areas, &(&1.id == "building")).counts.suspect == 1
    assert CheckEmbeddingModel.run(s.d) == :ok
  end

  @doc "answers a repeated request with the stored result"
  def answers_a_repeated_request(stores) do
    s = Scenario.new(stores)
    cmd = Scenario.proposal("projects", Scenario.wool())
    {:ok, first} = Propose.run(s.d, "marta", cmd)
    assert Propose.run(s.d, "marta", cmd) == {:ok, first}
    assert length(s.d.claims.list(s.d.scope, %{})) == 1
  end

  @doc "merges duplicates and moves their links"
  def merges_duplicates(stores) do
    s = Scenario.new(stores)
    wool = Scenario.publish(s, "building", Scenario.wool())
    copy = Scenario.publish(s, "building", "Facades in zone B take 8 cm of mineral wool.")

    {:ok, _} =
      Link.run(s.d, "ana", %{request_id: req(), from: "project:x", to: copy, type: :uses})

    {:ok, _} =
      Dispute.run(s.d, "pedro", %{
        request_id: req(),
        id: copy,
        type: :duplicate,
        against: wool,
        reason: "Same thing"
      })

    assert %{ok: true} = Scenario.decide_on(s, "ana", copy, :merge, merge_into: wool)

    {:ok, traced} = Trace.run(s.d, "ana", %{id: wool})
    assert Enum.map(traced.nodes, & &1.id) == ["project:x"]
    assert Enum.any?(Scenario.notices_for(s, "pedro"), &(&1 =~ "merged into"))
  end

  @doc "disputes a claim, escalates and resolves it"
  def disputes_escalates_resolves(stores) do
    s = Scenario.new(stores)
    wool = Scenario.publish(s, "building", Scenario.wool())

    {:ok, %{dispute_id: dispute_id}} =
      Dispute.run(s.d, "pedro", %{
        request_id: req(),
        id: wool,
        type: :doubtful,
        reason: "6 cm on site."
      })

    assert Scenario.state_of(s, wool) == :disputed
    {:ok, found} = Search.run(s.d, "pedro", %{question: Scenario.wool()})
    assert hd(found.results).notice =~ "6 cm on site."

    Scenario.advance_days(s, 15)
    {:ok, %{escalated: escalated}} = EscalateDisputes.run(s.d)
    assert [%{dispute: ^dispute_id, level: 1, to: "role:quality"}] = escalated

    assert %{ok: true} = Scenario.decide_on(s, "ana", dispute_id, :approve)
    assert Scenario.state_of(s, wool) == :active
  end

  @doc "turns a reported question into a resolved gap"
  def reported_question_to_resolved_gap(stores) do
    s = Scenario.new(stores)

    {:ok, _} =
      Subscribe.run(s.d, "pedro", %{request_id: req(), target: %{area: "building"}})

    question = "Which stone supplier in Castellón?"

    {:ok, %{gap_id: gap_id}} =
      ReportGap.run(s.d, "pedro", %{
        request_id: req(),
        question: question,
        suggested_area: "building"
      })

    {:ok, again} = ReportGap.run(s.d, "marta", %{request_id: req(), question: question})
    assert %{gap_id: ^gap_id, is_new: false, count: 2} = again

    {:ok, _} =
      Dispute.run(s.d, "marta", %{
        request_id: req(),
        id: Scenario.publish(s, "building", Scenario.wool()),
        type: :doubtful,
        reason: "?"
      })

    {:ok, %{review: review}} = Explore.run(s.d, "ana", %{mode: :to_review})

    assert review.totals == %{
             proposals: 0,
             disputes: 1,
             gaps: 1,
             predicted: 0,
             skill_versions: 0,
             pointers: 0,
             pointer_revisions: 0
           }

    {:ok, popular} = Explore.run(s.d, "ana", %{mode: :popular})
    assert %{gap_id: ^gap_id} = hd(popular.items)

    answer =
      Scenario.publish(s, "building", "Stone supplier in Castellón: Piedras Sur.",
        resolves_gap: gap_id
      )

    assert %{state: :resolved, proposal: ^answer} = s.d.gaps.get(s.d.scope, gap_id)
    assert Enum.any?(Scenario.notices_for(s, "marta"), &(&1 =~ "now has an answer"))

    assert Enum.any?(
             Scenario.notices_for(s, "pedro"),
             &(&1 =~ "Changed" or &1 =~ answer)
           )
  end

  @doc "notifies a subscribed query"
  def notifies_a_subscribed_query(stores) do
    s = Scenario.new(stores)

    for _ <- 1..2,
        do:
          {:ok, _} =
            Subscribe.run(s.d, "pedro", %{
              request_id: req(),
              target: %{query: Scenario.wool()}
            })

    Scenario.publish(s, "building", Scenario.wool())

    assert length(Scenario.notices_for(s, "pedro")) == 1
  end

  @doc "imports pre-extracted claims for review"
  def imports_pre_extracted(stores) do
    s = Scenario.new(stores)
    excerpt = "Roofs use a 1.5 mm EPDM membrane."

    {:ok, result} =
      Ingest.run(s.d, "ana", %{
        request_id: req(),
        area: "building",
        mode: :pre_extracted,
        source: %{location: "drive://roofs.pdf"},
        claims: [
          %{
            text: excerpt,
            excerpt: excerpt,
            excerpt_fingerprint: TargetKind.fingerprint(excerpt)
          }
        ]
      })

    assert result.status == :queued

    {:ok, run} = RunImports.run(s.d)
    assert length(run.finished) == 1
    [candidate] = s.d.claims.list(s.d.scope, %{states: [:proposed]})
    assert %{origin: :local, text: ^excerpt} = candidate

    assert %{ok: true} = Scenario.decide_on(s, "ana", candidate.id, :approve)

    assert [%{kind: :approved, claim_text: ^excerpt}] =
             s.d.guides.similar(s.d.scope, "building", excerpt, 5)

    assert RunImports.run(s.d) == {:ok, %{finished: [], failed: [], pending: []}}
  end

  @doc "warns, expires, and purges old subscriptions"
  def warns_expires_purges(stores) do
    s = Scenario.new(stores)
    norm = Scenario.publish(s, "regulations", Scenario.norm())
    {:ok, _} = Subscribe.run(s.d, "pedro", %{request_id: req(), target: %{claim: norm}})

    Scenario.advance_days(s, 175)
    assert {:ok, %{warned: [^norm]}} = ExpireClaims.run(s.d)
    assert {:ok, %{warned: []}} = ExpireClaims.run(s.d)
    Scenario.advance_days(s, 10)
    assert {:ok, %{expired: [^norm]}} = ExpireClaims.run(s.d)

    assert PurgeSubscriptions.run(s.d) == {:ok, %{removed: 1}}
  end

  @doc "explores: generated questions are cached and failed searches become predicted gaps"
  def explores(stores) do
    s = Scenario.new(stores)
    Scenario.publish(s, "building", Scenario.wool())

    ScriptedLlm.respond(s.env, fn _ ->
      %{"questions" => [%{"index" => 0, "question" => Scenario.wool()}]}
    end)

    {:ok, first} = Explore.run(s.d, "ana", %{mode: :answerable})
    ScriptedLlm.respond(s.env, fn _ -> raise "must come from the cache" end)
    assert Explore.run(s.d, "ana", %{mode: :answerable}) == {:ok, first}

    # ADR-036: one failed search is not a gap; the same question twice is.
    {:ok, _} = Search.run(s.d, "pedro", %{question: "Who signs the final certificate?"})
    {:ok, _} = Search.run(s.d, "ana", %{question: "Who signs the final certificate?"})
    {:ok, gaps} = Explore.run(s.d, "ana", %{mode: :likely_gaps})

    assert [%{question: "Who signs the final certificate?", gap_kind: :predicted}] =
             gaps.items

    assert "GapPredicted" in Scenario.events(s)
  end
end
