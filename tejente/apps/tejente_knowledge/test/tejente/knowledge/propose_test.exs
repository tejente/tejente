defmodule Tejente.Knowledge.ProposeTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Test.InMemory.{OMap, Vault}

  @partition "In Benimaclet the 7 cm plasterboard partition failed acoustic insulation; use 10 cm."

  defp propose(%{d: d}, actor, cmd) do
    {:ok, r} = Propose.run(d, actor, cmd)
    r
  end

  describe "propose" do
    test "PR1 publishes directly in an open area and indexes the claim" do
      w = setup()
      r = propose(w, "marta", cmd(area: "projects", text: @partition))

      assert r.status == :published
      c = claim(w, r.claim_id)
      assert c.state == :active
      assert c.owner == "role:partner"
      assert OMap.has?(db(w).vectors, c.id)
      assert "ClaimPublished" in event_types(w)
    end

    test "PR2 queues in a reviewed area and notifies the owner role once" do
      w = setup()

      r =
        propose(
          w,
          "pedro",
          cmd(area: "building-solutions", text: "Ventilated facade uses 8 cm mineral wool.")
        )

      assert %{status: :queued, queued_for: "role:site-manager"} = r
      assert claim(w, r.claim_id).state == :proposed
      refute OMap.has?(db(w).vectors, r.claim_id)
      assert length(delivered(w, "role:site-manager")) == 1
    end

    test "PR3 sets no validity at proposal time (the TTL applies on approval)" do
      w = setup()

      r =
        propose(
          w,
          "luis",
          cmd(area: "regulations", text: "CTE DB-HE: maximum transmittance in zone B is 0.41.")
        )

      assert r.status == :queued
      # set at approval, not at proposal
      assert claim(w, r.claim_id).valid_until == nil
    end

    test "PR4 rejects a protected-area proposal without an official source" do
      w = setup()

      r =
        propose(
          w,
          "luis",
          cmd(
            area: "regulations",
            text: "Zone B transmittance is 0.41.",
            source: %{location: "blog://someone", official: false}
          )
        )

      assert r.status == :rejected
      assert :official_source_required in Enum.map(r.violations, & &1.code)
      assert OMap.size(db(w).claims) == 0
    end

    test "PR5 rejects forbidden data and says what was found" do
      w = setup()

      r =
        propose(
          w,
          "pedro",
          cmd(
            area: "building-solutions",
            text: "Ask the supplier at sales@aluminios.es for lead times."
          )
        )

      assert r.status == :rejected
      assert [%{code: :forbidden_data, message: message} | _] = r.violations
      assert message =~ "sales@aluminios.es"
    end

    test "PR6 validates a dry run without writing anything" do
      w = setup()
      r = propose(w, "marta", cmd(area: "projects", text: @partition, dry_run: true))

      assert r.status == :dry_run_ok
      assert OMap.size(db(w).claims) == 0
      assert db(w).events == []
    end

    test "PR7 flags a possible duplicate without blocking it" do
      w = setup()
      first = propose(w, "marta", cmd(area: "projects", text: @partition))
      second = propose(w, "marta", cmd(area: "projects", text: @partition))

      assert second.status == :published
      assert second.possible_duplicate.id == first.claim_id
    end

    test "DU1 a dry run lists the claims like the new one, closest first" do
      w =
        Tejente.Knowledge.Test.Fixture.setup(
          config: [duplicate_threshold: 0.99, similar_threshold: 0.6]
        )

      text = "The bid for the Benimaclet project closes on Friday at noon."
      add = &propose(w, "marta", cmd(area: "projects", text: &1)).claim_id
      same = add.(text)
      close = add.("The bid for the Benimaclet project closes on Monday at noon.")
      closer = add.("The bid for the Benimaclet project closes on Friday at one.")
      doubted = add.("The bid for the Benimaclet project opens on Friday at noon.")
      _far = add.("Roofs use EPDM membranes.")

      {:ok, _} =
        Dispute.run(w.d, "pedro", %{
          request_id: req(),
          id: doubted,
          type: :doubtful,
          reason: "Not sure"
        })

      dry = propose(w, "marta", cmd(area: "projects", text: text, dry_run: true))

      assert dry.status == :dry_run_ok
      assert dry.possible_duplicate.id == same
      assert [first, _, _] = dry.similar
      assert %{id: ^same, state: :active, text: ^text, score: score} = first
      assert score >= 0.99

      assert Enum.map(dry.similar, & &1.score) ==
               dry.similar |> Enum.map(& &1.score) |> Enum.sort(:desc)

      assert Enum.all?(dry.similar, &(&1.id in [same, close, closer, doubted]))

      # A disputed claim is still the one to change, not to repeat.
      doubtful =
        propose(
          w,
          "marta",
          cmd(
            area: "projects",
            text: "The bid for the Benimaclet project opens on Friday at noon.",
            dry_run: true
          )
        )

      assert [%{id: ^doubted, state: :disputed} | _] = doubtful.similar
    end

    test "DU1 similar leaves out hidden claims, the claim being changed, and a real proposal" do
      w = Tejente.Knowledge.Test.Fixture.setup(config: [similar_threshold: 0.6])
      text = "The bid ceiling for Benimaclet is 1.2 million euros."

      hidden =
        propose(w, "marta", cmd(area: "projects", text: text, visibility: "role:partner")).claim_id

      seen = propose(w, "pedro", cmd(area: "projects", text: text, dry_run: true))
      refute Map.has_key?(seen, :similar)

      own =
        propose(
          w,
          "marta",
          cmd(area: "projects", text: text, type: :change, about: hidden, dry_run: true)
        )

      refute Map.has_key?(own, :similar)

      real = propose(w, "marta", cmd(area: "projects", text: text))
      refute Map.has_key?(real, :similar)
    end

    test "PR8 is idempotent by requestId" do
      w = setup()
      c = cmd(area: "projects", text: @partition)
      a = propose(w, "marta", c)
      b = propose(w, "marta", c)

      assert b == a
      assert OMap.size(db(w).claims) == 1
    end

    test "PR9 links the proposal to the open gap it resolves" do
      w = setup()

      :ok =
        w.d.gaps.save(tx(w.d), %Gap{
          id: "gap_58",
          question: "Which aluminium joinery supplier do we use in Castellón?",
          vector: [],
          vector_model: "hashing-64",
          area: "building-solutions",
          kind: :real,
          state: :open,
          requesters: ["pedro"],
          count: 3
        })

      r =
        propose(
          w,
          "pedro",
          cmd(
            area: "building-solutions",
            text: "In Castellón we use Aluminios Levante.",
            resolves_gap: "gap_58"
          )
        )

      assert %Gap{state: :proposed, proposal: proposal} = OMap.get(db(w).gaps, "gap_58")
      assert proposal == r.claim_id
    end

    test "PR10 requires 'about' for changes, notes and translations" do
      w = setup()
      r = propose(w, "pedro", cmd(area: "building-solutions", text: "10 cm now.", type: :change))
      assert :about_required in Enum.map(r.violations, & &1.code)
    end

    test "PR12 a change keeps the type and scope it does not send" do
      w = setup()
      pointer = %{system: "erp", locator: "prices/plasterboard"}

      rule =
        active_claim(w,
          area: "projects",
          text: "Plasterboard is 10 cm.",
          claim_type: :rule,
          scope: %{country: "es"}
        )

      price =
        active_claim(w,
          area: "projects",
          text: "Price of plasterboard.",
          type: :pointer,
          pointer: pointer
        )

      for {id, text} <- [{rule, "Plasterboard is 12 cm."}, {price, "Current plasterboard price."}],
          do: propose(w, "marta", cmd(area: "projects", type: :change, about: id, text: text))

      assert %{version: 2, type: :rule, scope: %{country: "es"}} = claim(w, rule)
      assert %{version: 2, type: :pointer, pointer: ^pointer} = claim(w, price)

      sent = %{claim_type: :decision, scope: %{}}

      propose(
        w,
        "marta",
        cmd(Map.merge(sent, %{area: "projects", type: :change, about: rule, text: "8 cm."}))
      )

      assert %{version: 3, type: :decision, scope: scope} = claim(w, rule)
      assert scope == %{}
    end

    test "PR11 stores the source file in the vault before publishing" do
      w = setup()

      r =
        propose(
          w,
          "marta",
          cmd(
            area: "projects",
            text: @partition,
            source: %{
              location: "drive://minutes/2026-12-04.pdf",
              excerpt: @partition,
              file: %{content: "pdf", name: "acta.pdf", media_type: "application/pdf"}
            }
          )
        )

      c = claim(w, r.claim_id)
      assert c.source.mode == :hybrid
      assert Map.has_key?(Vault.files(w.d.scope), c.source.vault_ref)
      assert "SourceCaptured" in event_types(w)
    end
  end
end
