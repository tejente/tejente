defmodule Tejente.Knowledge.SchedulerBackgroundTest do
  # The six `background` tests again, now triggered through the scheduler (ADR-033, B4): the same
  # use cases, one run per active network, behind the tick of their process.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Knowledge.Test.InMemory.{Clock, OMap}

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."

  setup_all do: Tejente.Knowledge.Test.Postgres.real_connections()

  defp tick(w, process) do
    %{status: :ran, networks: %{"acme" => {:ok, r}}} =
      Scheduler.tick(process,
        handle: w.env,
        deps: fn _network -> w.d end,
        network_status: Tejente.Knowledge.Test.InMemory.NetworkStatus
      )

    r
  end

  defp expire(w), do: tick(w, :expire_claims)
  defp escalate(w), do: tick(w, :escalate_disputes)

  defp decide(w, actor, cmd) do
    {:ok, r} = Decide.run(w.d, actor, Map.put(cmd, :request_id, req()))
    r
  end

  defp dispute(w, id) do
    {:ok, r} =
      Dispute.run(w.d, "pedro", %{
        request_id: req(),
        id: id,
        type: :doubtful,
        reason: "6 cm on site."
      })

    r
  end

  defp summaries(w, who),
    do: w |> delivered(who) |> Enum.flat_map(fn n -> Enum.map(n.notice.items, & &1.summary) end)

  describe "expireClaims (ADR-010)" do
    test "BG1 warns the owner once, 14 days before expiry" do
      w = setup()
      # P1Y
      wool = active_claim(w, area: "building-solutions", text: @wool)
      Clock.advance_days(w.env, 365 - 14)

      assert expire(w) == %{warned: [wool], expired: []}
      assert expire(w) == %{warned: [], expired: []}
      assert Enum.any?(summaries(w, "role:site-manager"), &(&1 =~ "expires on"))
      assert claim(w, wool).state == :active
    end

    test "BG1 a renewal re-arms the warning for the new date" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)
      Clock.advance_days(w.env, 360)
      expire(w)
      decide(w, "ana", %{ids: [wool], action: :renew})
      Clock.advance_days(w.env, 360)

      assert expire(w).warned == [wool]
    end

    test "BG2 expires overdue claims, makes dependents suspect, and renewal clears them" do
      w = setup()
      # P6M
      norm = active_claim(w, area: "regulations", text: @zone_b)
      wool = active_claim(w, area: "building-solutions", text: @wool)
      link(w, wool, norm)
      Clock.advance_days(w.env, 200)

      r = expire(w)
      assert r.expired == [norm]
      assert claim(w, norm).state == :expired
      assert claim(w, wool).state == :suspect

      assert Enum.map(claim(w, wool).suspicion_causes, &Map.take(&1, [:root, :origin, :ref])) ==
               [%{root: norm, origin: :expiry, ref: nil}]

      assert "ClaimExpired" in event_types(w)
      # idempotent
      assert expire(w).expired == []

      decide(w, "luis", %{ids: [norm], action: :renew})
      assert claim(w, norm).state == :active
      assert claim(w, wool).state == :active
    end
  end

  describe "escalateDisputes (ADR-010)" do
    test "BG3 climbs claim owner → steward → area owner, then only reminds" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)
      # owner differs from area owner
      :ok = w.d.claims.save(tx(w.d), %{claim(w, wool) | owner: "role:facade-lead"})
      %{dispute_id: dispute_id} = dispute(w, wool)

      # not due yet
      assert escalate(w).escalated == []

      steps =
        Enum.flat_map(1..4, fn _ ->
          Clock.advance_days(w.env, 14)
          Enum.map(escalate(w).escalated, &"#{&1.level}:#{&1.to}")
        end)

      assert steps == [
               "1:role:quality-lead",
               "2:role:site-manager",
               "3:role:site-manager",
               "4:role:site-manager"
             ]

      assert OMap.get(db(w).disputes, dispute_id).escalation_level == 4
      # escalation never decides
      assert claim(w, wool).state == :disputed
      assert Enum.any?(summaries(w, "pedro"), &(&1 =~ "escalated to role:quality-lead"))
    end

    test "BG3 uses the area deadline and skips repeated roles" do
      w = setup()
      # P7D, no steward
      norm = active_claim(w, area: "regulations", text: @zone_b)

      {:ok, _} =
        Dispute.run(w.d, "pedro", %{
          request_id: req(),
          id: norm,
          type: :doubtful,
          reason: "Revised in 2026."
        })

      Clock.advance_days(w.env, 7)

      assert [%{level: 1, to: "role:technical-architect"}] = escalate(w).escalated
    end

    test "BG3 a resolved dispute is not escalated" do
      w = setup()
      wool = active_claim(w, area: "building-solutions", text: @wool)
      %{dispute_id: dispute_id} = dispute(w, wool)
      decide(w, "ana", %{ids: [dispute_id], action: :approve})
      Clock.advance_days(w.env, 30)

      assert escalate(w).escalated == []
    end
  end
end
