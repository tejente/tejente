defmodule Tejente.Knowledge.SubscribeAreasTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{ExpireClaims, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Shared.Domain.{Area, AreaTree}

  alias Tejente.Knowledge.Subscriptions.Application.{
    DeliverNotices,
    ListAreas,
    PurgeSubscriptions,
    Subscribe
  }

  alias Tejente.Knowledge.Test.InMemory.{Clock, Notifier, OMap}

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."

  defp summaries(w, who),
    do: w |> delivered(who) |> Enum.flat_map(fn n -> Enum.map(n.notice.items, & &1.summary) end)

  defp subscribe(w, actor, cmd) do
    {:ok, r} = Subscribe.run(w.d, actor, Map.put(cmd, :request_id, req()))
    r
  end

  defp subscribe_error(w, actor, cmd) do
    {:error, e} = Subscribe.run(w.d, actor, Map.put(cmd, :request_id, req()))
    e.code
  end

  defp dispute(w, actor, id, reason) do
    {:ok, r} =
      Dispute.run(w.d, actor, %{request_id: req(), id: id, type: :doubtful, reason: reason})

    r
  end

  defp area(id), do: Enum.find(areas(), &(&1.id == id))

  defp child do
    bs = area("building-solutions")

    %Area{
      id: "facades",
      parent: "building-solutions",
      owner: "role:site-manager",
      policy: %{bs.policy | ttl: "P6M"}
    }
  end

  defp secret_area do
    projects = area("projects")

    %Area{
      id: "board",
      owner: "role:partner",
      policy: %{projects.policy | default_visibility: "role:partner"}
    }
  end

  defp env2, do: Tejente.Knowledge.Test.Fixture.setup(areas: areas() ++ [child(), secret_area()])

  defp list_areas(w, actor, cmd \\ %{}) do
    {:ok, r} = ListAreas.run(w.d, actor, cmd)
    r
  end

  describe "subscribe (ADR-012)" do
    test "SU1 a claim subscription is notified of changes, disputes and suspicion" do
      w = setup()
      norm = active_claim(w, area: "regulations", text: @zone_b)
      wool = active_claim(w, area: "building-solutions", text: @wool)
      link(w, wool, norm)
      subscribe(w, "marta", %{target: %{claim: wool}})

      active_claim(w,
        area: "regulations",
        type: :change,
        about: norm,
        text: "Zone B transmittance is 0.35."
      )

      dispute(w, "pedro", wool, "6 cm on site.")

      got = summaries(w, "marta")
      assert Enum.any?(got, &(String.starts_with?(&1, "Suspicion:") and &1 =~ wool))
      assert Enum.any?(got, &(String.starts_with?(&1, "Dispute:") and &1 =~ wool))
    end

    test "SU1 only the chosen events are notified" do
      w = setup()
      # P6M
      norm = active_claim(w, area: "regulations", text: @zone_b)

      subscribe(w, "marta", %{
        target: %{claim: norm},
        events: [:expiry],
        until: ~U[2027-09-01 00:00:00Z]
      })

      Clock.advance_days(w.env, 200)
      {:ok, _} = ExpireClaims.run(w.d)
      dispute(w, "pedro", norm, "Revised.")

      got = summaries(w, "marta")
      assert Enum.any?(got, &String.starts_with?(&1, "Expiry:"))
      refute Enum.any?(got, &String.starts_with?(&1, "Dispute:"))
    end

    test "CL6 an area subscription can be narrowed to a tag; tags pick the TTL" do
      areas =
        Enum.map(areas(), fn
          %{id: "building-solutions"} = a ->
            %{a | policy: %{a.policy | ttl: %{"prices" => "P3M", "default" => "P1Y"}}}

          a ->
            a
        end)

      w = Tejente.Knowledge.Test.Fixture.setup(areas: areas)

      subscribe(w, "marta", %{
        target: %{area: "building-solutions", tag: "prices"},
        events: [:change]
      })

      price =
        active_claim(w,
          area: "building-solutions",
          text: "Face brick from supplier X costs 0.52 per unit.",
          tags: ["prices"]
        )

      active_claim(w, area: "building-solutions", text: @wool)

      got = summaries(w, "marta")
      assert [only] = got
      assert only =~ price
      assert DateTime.compare(claim(w, price).valid_until, ~U[2027-03-10 10:00:00Z]) == :eq
    end

    test "SU1 a query subscription is notified of similar new claims only" do
      w = setup()
      subscribe(w, "marta", %{target: %{query: @wool}})
      active_claim(w, area: "building-solutions", text: @wool <> " Checked in 2026.")
      active_claim(w, area: "building-solutions", text: "Roof waterproofing uses EPDM membranes.")

      got = summaries(w, "marta")
      assert [only] = got
      assert only =~ ~r/^New on/
    end

    test "SU2 a second subscription to the same target merges; cancel removes it" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)
      a = subscribe(w, "marta", %{target: %{claim: wool}, events: [:change]})
      b = subscribe(w, "marta", %{target: %{claim: wool}, events: [:dispute]})
      assert %{merged: true, events: [:change, :dispute]} = b
      assert a.subscription_id == b.subscription_id

      id = b.subscription_id
      assert subscribe_error(w, "pedro", %{cancel: id}) == :not_found
      assert subscribe(w, "marta", %{cancel: id}) == %{cancelled: id}
      assert OMap.size(db(w).subscriptions) == 0
    end

    test "SU3 checks visibility when subscribing and again at delivery" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)

      secret =
        active_claim(w,
          area: "building-solutions",
          text: "Supplier discount agreement for 2027.",
          visibility: "role:site-manager"
        )

      assert subscribe_error(w, "pedro", %{target: %{claim: secret}}) == :not_found

      subscribe(w, "pedro", %{target: %{claim: wool}})
      dispute(w, "marta", wool, "6 cm.")
      # permission changed
      :ok = w.d.claims.save(tx(w.d), %{claim(w, wool) | visibility: "role:site-manager"})
      {:ok, _} = DeliverNotices.run(w.d)
      assert Notifier.to(w.env, "pedro") == []
    end

    test "SU4 one notice per recipient and event, and expired subscriptions are ignored and purged" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)
      subscribe(w, "marta", %{target: %{claim: wool}, events: [:dispute]})
      subscribe(w, "marta", %{target: %{area: "building-solutions"}, events: [:dispute]})
      dispute(w, "pedro", wool, "6 cm.")
      assert length(summaries(w, "marta")) == 1

      Clock.advance_days(w.env, 91)
      {:ok, _} = ReportGap.run(w.d, "pedro", %{request_id: req(), question: "unrelated"})
      assert PurgeSubscriptions.run(w.d) == {:ok, %{removed: 2}}
    end

    test "SU5 validates input" do
      w = setup()
      assert subscribe_error(w, "marta", %{}) == :invalid_input

      assert subscribe_error(w, "marta", %{
               target: %{area: "projects"},
               until: ~U[2030-01-01 00:00:00Z]
             }) == :invalid_input

      {:ok, r} =
        Propose.run(
          w.d,
          "marta",
          cmd(area: "projects", text: "Benimaclet uses wool.", tags: ["Bad Tag"])
        )

      assert Enum.map(r.violations, & &1.code) == [:invalid_tag]
    end
  end

  describe "list_areas (ADR-012)" do
    test "SU6 lists visible areas with owners, rules and counts" do
      w = env2()
      active_claim(w, area: "building-solutions", text: @wool)
      r = list_areas(w, "pedro")

      assert Enum.map(r, &{&1.id, &1.level}) == [
               {"building-solutions", 0},
               {"projects", 0},
               {"regulations", 0},
               {"facades", 1}
             ]

      assert %{
               owner: "role:site-manager",
               steward: "role:quality-lead",
               write_policy: :reviewed,
               counts: %{active: 1, suspect: 0, open_gaps: 0, predicted_gaps: 0, with_aliases: 0}
             } = Enum.find(r, &(&1.id == "building-solutions"))

      refute Map.has_key?(hd(r), :policy)
      assert "board" in Enum.map(list_areas(w, "marta"), & &1.id)
    end

    test "SU6 counts the gaps the use predicted for the area" do
      w = env2()

      :ok =
        w.d.gaps.save(tx(w.d), %Gap{
          id: "gap_pred",
          question: "Which supplier delivers the facade anchors?",
          kind: :predicted,
          state: :predicted,
          area: "building-solutions"
        })

      assert %{counts: %{open_gaps: 0, predicted_gaps: 1}} =
               Enum.find(list_areas(w, "pedro"), &(&1.id == "building-solutions"))

      assert %{counts: %{predicted_gaps: 0}} =
               Enum.find(list_areas(w, "pedro"), &(&1.id == "projects"))
    end

    test "SU6 counts the claims search can match by a phrasing or the words of their source" do
      w = env2()
      id = active_claim(w, area: "building-solutions", text: @wool)
      other = active_claim(w, area: "building-solutions", text: @wool <> " Checked in 2026.")

      # One with a phrasing, one only marked as processed: only the first can match.
      :ok =
        w.d.lexical.upsert(tx(w.d), "#{id}#q1", "¿Qué lana usamos en la fachada?", %{
          area: "building-solutions",
          kind: :claim,
          claim_id: id,
          origin: :alias,
          version: 1
        })

      :ok =
        w.d.lexical.upsert(tx(w.d), "#{other}#none", "", %{
          area: "building-solutions",
          kind: :claim,
          claim_id: other,
          origin: :alias,
          version: 1
        })

      assert %{counts: %{with_aliases: 1}} =
               Enum.find(list_areas(w, "pedro"), &(&1.id == "building-solutions"))
    end

    test "NL1 does not count the aliases of a claim for a role the actor lacks, in any state" do
      w = env2()
      seen = active_claim(w, area: "building-solutions", text: @wool)
      hidden = active_claim(w, area: "building-solutions", text: @wool <> " Board only.")
      claim = w.d.claims.get(w.d.scope, hidden)

      :ok =
        w.d.claims.save(tx(w.d), %{claim | visibility: "role:director", state: :suspect})

      for id <- [seen, hidden] do
        :ok =
          w.d.lexical.upsert(tx(w.d), "#{id}#q1", "¿Qué lana usamos?", %{
            area: "building-solutions",
            kind: :claim,
            claim_id: id,
            origin: :alias,
            version: 1
          })
      end

      assert %{counts: %{active: 1, suspect: 0, with_aliases: 1}} =
               Enum.find(list_areas(w, "pedro"), &(&1.id == "building-solutions"))
    end

    test "SU6 filters by root and depth, and includes the policy on request" do
      w = env2()

      assert Enum.map(list_areas(w, "pedro", %{root: "building-solutions", depth: 0}), & &1.id) ==
               ["building-solutions"]

      r = list_areas(w, "pedro", %{root: "building-solutions", include_policy: true})
      assert Enum.map(r, & &1.id) == ["building-solutions", "facades"]
      assert Enum.at(r, 1).policy.forbidden_data == ["email"]

      assert {:error, %{code: :not_found}} =
               ListAreas.run(w.d, "pedro", %{root: "nowhere"})
    end

    test "CL5 validateAreaTree: a child is never less restrictive than its parent" do
      assert AreaTree.validate(areas() ++ [child()]) == []
      c = child()
      loose = %{c | policy: %{c.policy | forbidden_data: [], default_visibility: "public"}}

      assert Enum.map(AreaTree.validate(areas() ++ [loose]), & &1.message) == [
               ~s(visibility "public" is less restrictive than parent's "internal"),
               "must also forbid email"
             ]
    end
  end

  test "MG12 the areas of a form are listed without counting, so without reading claims" do
    w = setup()
    d = %{w.d | claims: Tejente.Knowledge.Test.SpyClaimStore}

    assert {:ok, areas} = ListAreas.run(d, "pedro", %{depth: 5, counts: false})
    assert Enum.map(areas, & &1.id) == ["building-solutions", "projects", "regulations"]
    refute Enum.any?(areas, &Map.has_key?(&1, :counts))
  end

  test "MG12 counts what each area holds without reading its claims" do
    w = setup()
    active_claim(w, area: "projects", text: "The Benimaclet site opens at 7:30.")
    d = %{w.d | claims: Tejente.Knowledge.Test.SpyClaimStore}

    assert {:ok, areas} = ListAreas.run(d, "pedro", %{depth: 5})

    assert Enum.map(areas, &{&1.id, &1.counts.active, &1.counts.suspect}) == [
             {"building-solutions", 0, 0},
             {"projects", 1, 0},
             {"regulations", 0, 0}
           ]
  end
end
