defmodule Tejente.Knowledge.DisputeTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Subscriptions.Application.DeliverNotices
  alias Tejente.Knowledge.Test.InMemory.{Notifier, OMap}

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade uses 8 cm mineral wool in zone B."
  @wool_10 "Ventilated facade uses 10 cm mineral wool in zone B."

  defp scenario do
    w = setup()
    norm = active_claim(w, area: "regulations", text: @zone_b)
    wool = active_claim(w, area: "building-solutions", text: @wool)

    project =
      active_claim(w, area: "projects", text: "Benimaclet uses the 8 cm mineral wool facade.")

    link(w, wool, norm, :depends_on)
    link(w, project, wool, :uses)
    %{w: w, norm: norm, wool: wool, project: project}
  end

  defp dispute(%{d: d}, actor, cmd) do
    {:ok, r} = Dispute.run(d, actor, Map.put_new(cmd, :request_id, req()))
    r
  end

  defp code(%{d: d}, actor, cmd) do
    {:error, e} = Dispute.run(d, actor, Map.put_new(cmd, :request_id, req()))
    e.code
  end

  defp decide(%{d: d}, actor, cmd) do
    {:ok, r} = Decide.run(d, actor, Map.put_new(cmd, :request_id, req()))
    r
  end

  defp dispute_of(w, id), do: OMap.get(db(w).disputes, id)

  defp dispute_cause(root, ref), do: %{root: root, origin: :dispute, ref: ref}

  defp causes(w, id),
    do: Enum.map(claim(w, id).suspicion_causes, &Map.take(&1, [:root, :origin, :ref]))

  describe "dispute" do
    test "DI1 doubtful: claim disputed, dependents suspect, owner notified, escalation from policy" do
      %{w: w, norm: norm, wool: wool, project: project} = scenario()

      r =
        dispute(w, "pedro", %{
          id: norm,
          type: :doubtful,
          reason: "The 2026 revision changed zone B."
        })

      assert %{is_new: true, state: :disputed, notified: ["role:technical-architect"]} = r
      # P7D in regulations
      assert DateTime.compare(r.escalates_at, ~U[2026-12-17 10:00:00.000Z]) == :eq
      assert claim(w, wool).state == :suspect
      assert causes(w, wool) == [dispute_cause(norm, r.dispute_id)]
      assert claim(w, project).state == :suspect
      assert "DisputeOpened" in event_types(w)
      assert delivered(w, "role:technical-architect") != []
    end

    test "DI1 uses 14 days when the area sets no escalation deadline" do
      %{w: w, wool: wool} = scenario()
      r = dispute(w, "pedro", %{id: wool, type: :doubtful, reason: "On site we saw 6 cm."})
      assert DateTime.compare(r.escalates_at, ~U[2026-12-24 10:00:00.000Z]) == :eq
    end

    test "DI2 contradiction: both claims disputed and both owners notified" do
      %{w: w, norm: norm, wool: wool, project: project} = scenario()

      r =
        dispute(w, "pedro", %{
          id: wool,
          type: :contradiction,
          against: norm,
          reason: "8 cm no longer meets the new transmittance."
        })

      assert claim(w, wool).state == :disputed
      assert claim(w, norm).state == :disputed
      assert Enum.sort(r.notified) == ["role:site-manager", "role:technical-architect"]
      # project depends on wool directly and on norm transitively: one cause per root.
      assert causes(w, project) == [
               dispute_cause(wool, r.dispute_id),
               dispute_cause(norm, r.dispute_id)
             ]
    end

    test "DI3 duplicate: no state change, no cascade, owner gets the merge hint" do
      %{w: w, wool: wool, project: project} = scenario()

      dup =
        active_claim(w,
          area: "building-solutions",
          text: "Mineral wool 8 cm for ventilated facades (zone B)."
        )

      {:ok, _} = DeliverNotices.run(w.d)
      before = length(Notifier.deliveries(w.env))

      r =
        dispute(w, "pedro", %{id: dup, type: :duplicate, against: wool, reason: "Same solution."})

      assert r.state == :active
      assert claim(w, project).state == :active
      {:ok, _} = DeliverNotices.run(w.d)

      notice =
        w.env
        |> Notifier.deliveries()
        |> Enum.drop(before)
        |> Enum.find(&(&1.recipient == "role:site-manager"))

      assert hd(notice.notice.items).summary =~ "merge"
    end

    test "DI4 a second report on the same claim is added as evidence" do
      %{w: w, norm: norm} = scenario()
      first = dispute(w, "pedro", %{id: norm, type: :doubtful, reason: "Revision 2026."})
      second = dispute(w, "ana", %{id: norm, type: :doubtful, reason: "Also seen in the BOE."})

      assert %{dispute_id: id, is_new: false} = second
      assert id == first.dispute_id
      assert OMap.size(db(w).disputes) == 1
      assert dispute_of(w, first.dispute_id).reporters == ["pedro", "ana"]
      assert length(dispute_of(w, first.dispute_id).reasons) == 2
    end

    test "DI5 validates type-specific fields and the target state" do
      %{w: w, norm: norm, wool: wool} = scenario()

      {:ok, p} =
        Tejente.Knowledge.Claims.Application.Propose.run(
          w.d,
          "pedro",
          cmd(area: "building-solutions", text: "Roof uses EPDM.")
        )

      assert code(w, "pedro", %{id: wool, type: :contradiction, reason: "x"}) == :against_required

      assert code(w, "pedro", %{id: wool, type: :doubtful, against: norm, reason: "x"}) ==
               :against_not_allowed

      assert code(w, "pedro", %{id: wool, type: :duplicate, against: wool, reason: "x"}) ==
               :invalid_against

      assert code(w, "pedro", %{id: wool, type: :doubtful, reason: " "}) == :reason_required
      assert code(w, "pedro", %{id: p.claim_id, type: :doubtful, reason: "x"}) == :invalid_target
    end

    test "DI5 does not reveal claims the actor cannot see" do
      w = setup()

      secret =
        active_claim(w,
          area: "projects",
          text: "Client Turia budget cap.",
          visibility: "role:partner"
        )

      assert code(w, "pedro", %{id: secret, type: :doubtful, reason: "x"}) == :not_found
    end

    test "DI5 is idempotent by requestId" do
      %{w: w, norm: norm} = scenario()
      c = %{request_id: req(), id: norm, type: :doubtful, reason: "Revision 2026."}
      a = dispute(w, "pedro", c)
      b = dispute(w, "pedro", c)
      assert b == a
      assert length(dispute_of(w, a.dispute_id).reasons) == 1
    end
  end

  describe "resolving disputes with decide" do
    test "DI6 dismissing a contradiction restores both claims and clears every derived cause" do
      %{w: w, norm: norm, wool: wool, project: project} = scenario()

      r =
        dispute(w, "pedro", %{
          id: wool,
          type: :contradiction,
          against: norm,
          reason: "8 cm is not enough."
        })

      res =
        decide(w, "ana", %{
          ids: [r.dispute_id],
          action: :approve,
          reason: "Checked: 8 cm complies."
        })

      assert hd(res.results).ok
      assert %{state: :active, suspicion_causes: []} = claim(w, norm)
      # wool also depended on norm
      assert %{state: :active, suspicion_causes: []} = claim(w, wool)
      assert %{state: :active, suspicion_causes: []} = claim(w, project)
      assert delivered(w, "pedro") != []
    end

    test "DI7 upholding a contradiction archives the disputed claim and restores the other" do
      %{w: w, norm: norm, wool: wool, project: project} = scenario()

      r =
        dispute(w, "pedro", %{
          id: wool,
          type: :contradiction,
          against: norm,
          reason: "8 cm is not enough."
        })

      decide(w, "ana", %{ids: [r.dispute_id], action: :archive, reason: "Replaced by 10 cm."})

      assert claim(w, wool).state == :archived
      assert %{state: :active, suspicion_causes: []} = claim(w, norm)
      assert claim(w, project).state == :suspect
      assert causes(w, project) == [%{root: wool, origin: :archive, ref: nil}]
      refute dispute_of(w, r.dispute_id).open
    end

    test "DI6 dismissing a dispute does not clear a pending change from the same root" do
      %{w: w, norm: norm, wool: wool} = scenario()

      active_claim(w,
        area: "regulations",
        type: :change,
        about: norm,
        text: "Zone B transmittance is 0.35."
      )

      r =
        dispute(w, "pedro", %{id: norm, type: :doubtful, reason: "Is the 2026 value final?"})

      assert length(claim(w, wool).suspicion_causes) == 2

      decide(w, "luis", %{ids: [r.dispute_id], action: :approve})

      assert claim(w, norm).state == :active
      assert claim(w, wool).state == :suspect
      assert causes(w, wool) == [%{root: norm, origin: :change, ref: "v2"}]
    end

    test "DI8 only the owner of the disputed claim's area resolves it" do
      %{w: w, norm: norm} = scenario()
      r = dispute(w, "pedro", %{id: norm, type: :doubtful, reason: "x"})
      res = decide(w, "ana", %{ids: [r.dispute_id], action: :approve})
      assert hd(res.results).error.code == :forbidden
    end

    test "DI7 a duplicate is upheld with merge, which closes the dispute" do
      %{w: w, wool: wool} = scenario()
      dup = active_claim(w, area: "building-solutions", text: @wool_10)

      r =
        dispute(w, "pedro", %{id: dup, type: :duplicate, against: wool, reason: "Same thing."})

      via_archive = decide(w, "ana", %{ids: [r.dispute_id], action: :archive, reason: "dup"})
      assert hd(via_archive.results).error.code == :invalid_action

      merged = decide(w, "ana", %{ids: [dup], action: :merge, merge_into: wool})
      assert "#{r.dispute_id} closed (merged)" in hd(merged.results).effects
      refute dispute_of(w, r.dispute_id).open
    end
  end
end
