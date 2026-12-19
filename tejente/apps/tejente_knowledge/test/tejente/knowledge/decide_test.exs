defmodule Tejente.Knowledge.DecideTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Test.FlakyGraph
  alias Tejente.Knowledge.Test.InMemory.OMap

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade uses 8 cm mineral wool in zone B."

  defp propose(%{d: d}, actor, cmd) do
    {:ok, r} = Propose.run(d, actor, cmd)
    r
  end

  defp decide(%{d: d}, actor, cmd) do
    {:ok, r} = Decide.run(d, actor, cmd)
    r
  end

  defp gap(fields) do
    struct!(
      Gap,
      Keyword.merge([vector: [], vector_model: "hashing-64", kind: :real, state: :open], fields)
    )
  end

  defp gap_of(w, id), do: OMap.get(db(w).gaps, id)
  defp error_code(res), do: res.results |> hd() |> Map.get(:error, %{}) |> Map.get(:code)

  describe "decide" do
    test "CL6 approves a new claim: active, indexed, default TTL applied" do
      w = setup()
      r = propose(w, "luis", cmd(area: "regulations", text: @zone_b))
      res = decide(w, "luis", %{request_id: req(), ids: [r.claim_id], action: :approve})

      assert hd(res.results).ok
      c = claim(w, r.claim_id)
      assert c.state == :active
      # P6M
      assert DateTime.compare(c.valid_until, ~U[2027-06-10 10:00:00.000Z]) == :eq
      assert OMap.has?(db(w).vectors, c.id)
    end

    test "DE1 approving a change creates a new version and cascades suspicion across areas" do
      w = setup()
      norm = active_claim(w, area: "regulations", text: @zone_b)
      wool = active_claim(w, area: "building-solutions", text: @wool)

      project =
        active_claim(w, area: "projects", text: "Benimaclet uses the 8 cm mineral wool facade.")

      link(w, wool, norm, :depends_on)
      link(w, project, wool, :uses)

      change =
        propose(
          w,
          "luis",
          cmd(
            area: "regulations",
            type: :change,
            about: norm,
            text: "CTE DB-HE 2026: zone B transmittance is 0.35."
          )
        )

      res = decide(w, "luis", %{request_id: req(), ids: [change.claim_id], action: :approve})

      assert hd(res.results).ok

      assert %{version: 2, state: :active, text: "CTE DB-HE 2026: zone B transmittance is 0.35."} =
               claim(w, norm)

      assert %{state: :archived, merged_into: ^norm} = claim(w, change.claim_id)
      assert %{state: :suspect, suspicion_causes: [cause]} = claim(w, wool)
      assert %{root: ^norm, origin: :change, ref: "v2"} = cause
      # transitive
      assert %{state: :suspect, suspicion_causes: [^cause]} = claim(w, project)
      assert delivered(w, "role:site-manager") != []
      assert delivered(w, "role:partner") != []
    end

    test "CL4 a suspect claim returns to active only when all its causes are gone (invariant 9)" do
      w = setup()
      n1 = active_claim(w, area: "regulations", text: @zone_b)

      n2 =
        active_claim(w,
          area: "regulations",
          text: "CTE DB-HR: airborne sound insulation between units is 50 dBA."
        )

      detail =
        active_claim(w, area: "building-solutions", text: "Party wall detail with 10 cm wool.")

      link(w, detail, n1)
      link(w, detail, n2)

      active_claim(w,
        area: "regulations",
        type: :change,
        about: n1,
        text: "Zone B transmittance is 0.35."
      )

      active_claim(w,
        area: "regulations",
        type: :change,
        about: n2,
        text: "Airborne sound insulation is 52 dBA."
      )

      assert Enum.map(claim(w, detail).suspicion_causes, & &1.root) == [n1, n2]

      decide(w, "luis", %{request_id: req(), ids: [n1], action: :renew})

      assert %{state: :suspect, suspicion_causes: [%{root: ^n2, origin: :change, ref: "v2"}]} =
               claim(w, detail)

      decide(w, "luis", %{request_id: req(), ids: [n2], action: :renew})
      assert %{state: :active, suspicion_causes: []} = claim(w, detail)
    end

    test "DE2 archiving makes dependents suspect" do
      w = setup()
      norm = active_claim(w, area: "regulations", text: @zone_b)
      wool = active_claim(w, area: "building-solutions", text: @wool)
      link(w, wool, norm)

      res =
        decide(w, "luis", %{request_id: req(), ids: [norm], action: :archive, reason: "Repealed"})

      assert "#{wool} suspect" in hd(res.results).effects
      assert claim(w, norm).state == :archived
      refute OMap.has?(db(w).vectors, norm)
    end

    test "DE3 rejecting requires a reason and reopens the linked gap" do
      w = setup()

      :ok =
        w.d.gaps.save(
          tx(w.d),
          gap(
            id: "gap_58",
            question: "Which joinery supplier in Castellón?",
            area: "building-solutions",
            requesters: ["pedro"],
            count: 1
          )
        )

      r =
        propose(
          w,
          "pedro",
          cmd(
            area: "building-solutions",
            text: "We use Aluminios Levante.",
            resolves_gap: "gap_58"
          )
        )

      no_reason = decide(w, "ana", %{request_id: req(), ids: [r.claim_id], action: :reject})
      assert error_code(no_reason) == :reason_required

      decide(w, "ana", %{
        request_id: req(),
        ids: [r.claim_id],
        action: :reject,
        reason: "We changed supplier in 2026"
      })

      assert claim(w, r.claim_id).state == :rejected
      assert %{state: :open, proposal: nil} = gap_of(w, "gap_58")
      assert delivered(w, "pedro") != []
    end

    test "DE4 approving resolves the gap and notifies who asked" do
      w = setup()

      :ok =
        w.d.gaps.save(
          tx(w.d),
          gap(
            id: "gap_58",
            question: "Which joinery supplier in Castellón?",
            area: "building-solutions",
            requesters: ["pedro", "marta"],
            count: 2
          )
        )

      r =
        propose(
          w,
          "pedro",
          cmd(
            area: "building-solutions",
            text: "We use Aluminios Levante.",
            resolves_gap: "gap_58"
          )
        )

      decide(w, "ana", %{request_id: req(), ids: [r.claim_id], action: :approve})

      assert gap_of(w, "gap_58").state == :resolved
      assert length(delivered(w, "marta")) == 1
    end

    test "DE5 batches are not all-or-nothing" do
      w = setup()

      ok =
        propose(
          w,
          "pedro",
          cmd(area: "building-solutions", text: "Roof waterproofing: EPDM membrane.")
        )

      already = active_claim(w, area: "building-solutions", text: @wool)

      res =
        decide(w, "ana", %{
          request_id: req(),
          ids: [ok.claim_id, already, "claim_missing"],
          action: :approve
        })

      assert Enum.map(res.results, & &1.ok) == [true, false, false]
      assert Enum.at(res.results, 1).error.code == :invalid_transition
      assert Enum.at(res.results, 2).error.code == :not_found
      assert claim(w, ok.claim_id).state == :active
    end

    test "DE6 only owners decide; agents only through a delegation that covers the action" do
      w = setup()

      p =
        propose(
          w,
          "pedro",
          cmd(area: "building-solutions", text: "Face brick from supplier X costs 0.62 €/unit.")
        )

      approve = fn actor ->
        decide(w, actor, %{request_id: req(), ids: [p.claim_id], action: :approve})
      end

      by_employee = approve.("pedro")
      by_agent_with_owner_role = approve.("agent:minutes")
      by_delegated_agent = approve.("agent:prices")

      assert Enum.map([by_employee, by_agent_with_owner_role, by_delegated_agent], &error_code/1) ==
               [:forbidden, :forbidden, :forbidden]

      approve.("ana")

      renew =
        decide(w, "agent:prices", %{request_id: req(), ids: [p.claim_id], action: :renew})

      assert hd(renew.results).ok
    end

    test "DE9 is idempotent by requestId" do
      w = setup()
      p = propose(w, "pedro", cmd(area: "building-solutions", text: @wool))
      c = %{request_id: req(), ids: [p.claim_id], action: :approve}

      a = decide(w, "ana", c)
      b = decide(w, "ana", c)
      assert b == a
      assert hd(b.results).ok
    end

    test "DE7 close_gap with live_data requires an active pointer" do
      w = setup()

      :ok =
        w.d.gaps.save(
          tx(w.d),
          gap(
            id: "gap_7",
            question: "How much did we invoice in November?",
            area: "projects",
            requesters: ["pedro"],
            count: 1
          )
        )

      without =
        decide(w, "marta", %{
          request_id: req(),
          ids: ["gap_7"],
          action: :close_gap,
          close_reason: :live_data
        })

      assert error_code(without) == :pointer_required

      pointer =
        active_claim(w,
          area: "projects",
          type: :pointer,
          text:
            "Monthly invoicing is in SAP report FI-23; closed on day 5; excludes credit notes.",
          pointer: %{system: "sap", locator: "FI-23"}
        )

      with_pointer =
        decide(w, "marta", %{
          request_id: req(),
          ids: ["gap_7"],
          action: :close_gap,
          close_reason: :live_data,
          pointer: pointer
        })

      assert hd(with_pointer.results).ok
      assert %{state: :closed, close_reason: :live_data, proposal: ^pointer} = gap_of(w, "gap_7")
    end

    test "DE8 merge archives one claim and repoints its links to the survivor" do
      w = setup()
      keep = active_claim(w, area: "building-solutions", text: @wool)

      dup =
        active_claim(w,
          area: "building-solutions",
          text: "Mineral wool 8 cm for ventilated facades (zone B)."
        )

      link(w, "project:benimaclet", dup, :uses)

      res = decide(w, "ana", %{request_id: req(), ids: [dup], action: :merge, merge_into: keep})

      assert hd(res.results).ok
      assert %{state: :archived, merged_into: ^keep} = claim(w, dup)
      assert db(w).edges == [%{from: "project:benimaclet", to: keep, type: :uses}]
    end

    test "DE5 rolls back every effect of an item when it fails mid-transaction" do
      w = setup()
      norm = active_claim(w, area: "regulations", text: @zone_b)
      wool = active_claim(w, area: "building-solutions", text: @wool)
      link(w, wool, norm)
      before = length(db(w).events)
      # 1st walk computes the locks (outside the transaction); the 2nd, inside it, fails.
      FlakyGraph.arm(2)
      flaky = %{w | d: %{w.d | graph: FlakyGraph}}

      res =
        decide(flaky, "luis", %{
          request_id: req(),
          ids: [norm],
          action: :archive,
          reason: "Repealed"
        })

      assert error_code(res) == :internal_error
      assert claim(w, norm).state == :active
      assert length(db(w).events) == before
    end
  end
end
