defmodule Tejente.Knowledge.SearchTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause
  alias Tejente.Knowledge.Test.InMemory.UsageLog

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @q "What insulation do we use on the ventilated facade in zone B?"

  defp search(%{d: d}, actor, cmd) do
    {:ok, r} = Search.run(d, actor, cmd)
    r
  end

  defp ids(r), do: Enum.map(r.results, & &1.id)
  defp usage(w), do: UsageLog.entries(w.d.scope)

  describe "search" do
    test "MG9 looking for the target of a link is not use of the network" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)

      assert {:ok, r} = Search.run(w.d, "pedro", %{question: @wool}, %{record: false})
      assert ids(r) == [wool]
      assert usage(w) == []
    end

    test "SE1 finds an active claim with owner, validity and source, and logs the query as answered" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)
      events = length(db(w).events)

      r = search(w, "pedro", %{question: @q})

      assert r.answered
      hit = hd(r.results)

      assert %{
               id: ^wool,
               state: :active,
               owner: "role:site-manager",
               source: %{location: "drive://minutes/2026-12-04.pdf"}
             } = hit

      assert %DateTime{} = hit.valid_until
      assert hit.matched_by == [:meaning, :terms]

      assert [%{actor: "pedro", question: @q, answered: true, result_ids: [^wool]}] = usage(w)
      # a read writes no domain event
      assert length(db(w).events) == events
    end

    test "SE1 matches exact terms such as regulation codes" do
      w = setup()
      norm = active_claim(w, area: "regulations", text: @zone_b)
      r = search(w, "pedro", %{question: "DB-HE"})
      assert hd(r.results).id == norm
      assert :terms in hd(r.results).matched_by
    end

    test "SE2 marks suspect claims with the root cause instead of hiding them" do
      w = setup()
      norm = active_claim(w, area: "regulations", text: @zone_b)
      wool = active_claim(w, area: "building-solutions", text: @wool)
      link(w, wool, norm)

      active_claim(w,
        area: "regulations",
        type: :change,
        about: norm,
        text: "CTE DB-HE 2026: zone B transmittance is 0.35."
      )

      hit = Enum.find(search(w, "pedro", %{question: @q}).results, &(&1.id == wool))

      assert hit.state == :suspect
      assert hit.notice == "depends on #{norm}, which changed (v2)"
    end

    test "SE2 marks disputed claims with the dispute reason" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)

      {:ok, _} =
        Dispute.run(w.d, "pedro", %{
          request_id: req(),
          id: wool,
          type: :doubtful,
          reason: "On site we found 6 cm."
        })

      hit = hd(search(w, "pedro", %{question: @q}).results)
      assert %{state: :disputed, notice: "disputed (doubtful): On site we found 6 cm."} = hit
    end

    test "SE2 shows expired claims behind active ones, with the expiry date" do
      w = setup()
      old = active_claim(w, area: "building-solutions", text: @wool)

      fresh =
        active_claim(w,
          area: "building-solutions",
          text: "Ventilated facade insulation in zone B: 10 cm mineral wool."
        )

      :ok = w.d.claims.save(tx(w.d), %{claim(w, old) | state: :expired})

      r = search(w, "pedro", %{question: @q})

      assert ids(r) == [fresh, old]
      assert Enum.at(r.results, 1).notice =~ ~r/^expired on 2027-12-10/
    end

    test "SE3 an expired-only answer does not count as answered" do
      w = setup()
      old = active_claim(w, area: "building-solutions", text: @wool)
      :ok = w.d.claims.save(tx(w.d), %{claim(w, old) | state: :expired})

      r = search(w, "pedro", %{question: @q})
      assert %{answered: false, results: [%{id: ^old, state: :expired}]} = r
    end

    test "SE3 logs unanswered queries for explore" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)

      r =
        search(w, "pedro", %{question: "Which aluminium joinery supplier do we use in Castellón?"})

      refute r.answered
      assert %{answered: false} = hd(usage(w))
    end

    test "SE3 logs a weak answer apart from none" do
      w =
        Tejente.Knowledge.Test.Fixture.setup(
          config: [answer_threshold: 0.9, weak_threshold: 0.05]
        )

      active_claim(w, area: "building-solutions", text: @wool)

      r = search(w, "pedro", %{question: @q})
      refute r.answered
      assert %{answered: false, outcome: :weak, best_score: score} = hd(usage(w))
      assert score >= 0.05

      search(w, "pedro", %{question: "Quien firma el contrato de alquiler en Andorra"})
      assert %{outcome: :none, answered: false} = List.last(usage(w))
    end

    test "SE4 never returns what the actor cannot see" do
      w = setup()

      active_claim(w,
        area: "projects",
        text: "Client Turia facade budget cap is 120 €/m2.",
        visibility: "role:partner"
      )

      assert search(w, "pedro", %{question: "Turia facade budget"}).results == []
      assert length(search(w, "marta", %{question: "Turia facade budget"}).results) == 1
    end

    test "SE4 does not explain a cause whose root the actor cannot see" do
      w = setup()

      secret =
        active_claim(w,
          area: "projects",
          text: "Turia contract fixes the facade system.",
          visibility: "role:partner"
        )

      wool = active_claim(w, area: "building-solutions", text: @wool)

      :ok =
        w.d.claims.save(tx(w.d), %{
          claim(w, wool)
          | state: :suspect,
            suspicion_causes: [SuspicionCause.new(secret, :change, "v2")]
        })

      hit = hd(search(w, "pedro", %{question: @q}).results)
      assert hit.notice == "depends on a claim that changed"
    end

    test "SE5 filters by scope; claims without country apply everywhere" do
      w = setup()

      mx =
        active_claim(w,
          area: "projects",
          text: "Hotel expense limit per night is 2500 MXN.",
          scope: %{country: "MX"}
        )

      global =
        active_claim(w,
          area: "projects",
          text: "Hotel expense limit per night needs partner approval above it."
        )

      es =
        active_claim(w,
          area: "projects",
          text: "Hotel expense limit per night is 120 EUR.",
          scope: %{country: "ES"}
        )

      found =
        ids(
          search(w, "pedro", %{question: "hotel expense limit per night", scope: %{country: "ES"}})
        )

      assert es in found
      assert global in found
      refute mx in found
    end

    test "SE5 returns historical claims only when asked" do
      w = setup()

      old =
        active_claim(w,
          area: "projects",
          text: "Calle Sueca used 6 cm mineral wool in the facade."
        )

      c = %{claim(w, old) | state: :historical, effective_date: ~U[2015-03-01 00:00:00Z]}
      :ok = w.d.claims.save(tx(w.d), c)
      [vector] = Context.embed!(w.d, [c.text], :query)
      Context.index_claim(w.d, tx(w.d), c, vector)

      assert search(w, "pedro", %{question: "Calle Sueca facade wool"}).results == []

      r = search(w, "pedro", %{question: "Calle Sueca facade wool", include_historical: true})

      assert %{
               id: ^old,
               state: :historical,
               notice: "historical: true as of 2015-03-01, not current"
             } = hd(r.results)
    end

    test "SE5 returns pointers with system and locator" do
      w = setup()

      active_claim(w,
        area: "projects",
        type: :pointer,
        text: "Monthly invoicing is in SAP report FI-23; closed on day 5; excludes credit notes.",
        pointer: %{system: "sap", locator: "FI-23"}
      )

      hit = hd(search(w, "pedro", %{question: "How much did we invoice in November?"}).results)
      assert %{type: :pointer, pointer: %{system: "sap", locator: "FI-23"}} = hit
    end

    test "SE5 respects areas, explicit states and limit" do
      w = setup()
      active_claim(w, area: "regulations", text: @zone_b)
      wool = active_claim(w, area: "building-solutions", text: @wool)

      only_solutions = search(w, "pedro", %{question: "zone B", areas: ["building-solutions"]})
      assert ids(only_solutions) == [wool]
      assert length(search(w, "pedro", %{question: "zone B", limit: 1}).results) == 1
      assert search(w, "pedro", %{question: "zone B", states: [:suspect]}).results == []

      assert {:error, %{code: :question_required}} =
               Search.run(w.d, "pedro", %{question: "  "})

      assert {:error, %{code: :invalid_limit}} =
               Search.run(w.d, "pedro", %{question: "x", limit: 0})
    end
  end

  describe "pointers (ADR-040)" do
    test "SE8 a pointer result tells the agent it is live data and to read its locator" do
      w = setup()

      {:ok, %{claim_id: id}} =
        Tejente.Knowledge.Test.LegacyPointer.propose(w.d, "marta", %{
          request_id: req(),
          type: :pointer,
          area: "projects",
          text: "El precio del item 42 está en el ERP.",
          pointer: %{system: "sap", locator: "prices/item-42"},
          source: %{location: "sap://prices/item-42", excerpt: "Item 42 price"}
        })

      hit =
        w
        |> search("pedro", %{question: "precio del item 42"})
        |> Map.get(:results)
        |> Enum.find(&(&1.id == id))

      assert hit.type == :pointer
      assert hit.instruction =~ "Live data: do not answer with this text."
      assert hit.instruction =~ "Read prices/item-42 in sap"
    end

    test "SE8 an ordinary claim carries no instruction" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)

      hit =
        w |> search("pedro", %{question: @q}) |> Map.get(:results) |> Enum.find(&(&1.id == wool))

      refute Map.has_key?(hit, :instruction)
    end
  end

  describe "the unknown (ADR-041)" do
    test "SE9 a question the network does not know says so and tells the agent not to guess" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)

      r = search(w, "pedro", %{question: "¿Cuántos días de vacaciones hay en la empresa?"})

      assert r.answered == false
      assert r.outcome == :none
      assert r.guidance =~ "The network does not know this."
      assert r.guidance =~ "do not present these results as the answer"
      assert r.guidance =~ "report_gap"
    end

    test "SE9 an answered question carries no guidance" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)

      r = search(w, "pedro", %{question: @q})

      assert r.answered == true
      assert r.outcome == :answered
      refute Map.has_key?(r, :guidance)
    end

    test "SE9 a weak answer asks the agent to say it is not confirmed" do
      assert Search.guidance_for(:weak) =~ "not confirmed"
      assert Search.guidance_for(:answered) == nil
    end
  end
end
