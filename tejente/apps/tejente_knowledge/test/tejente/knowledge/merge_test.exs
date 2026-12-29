defmodule Tejente.Knowledge.MergeTest do
  # Guards for ADR-018: merging two claims never creates a depends_on cycle (invariant 8).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Disputes.Application.Dispute

  defp three(w, hidden \\ false) do
    a = active_claim(w, area: "building-solutions", text: "Alpha facades use mineral wool.")
    b = active_claim(w, area: "building-solutions", text: "Beta roofs use an EPDM membrane.")

    c =
      if hidden do
        # A claim the decider (owner of building-solutions) cannot see: it lives in another
        # area and its audience is role:partner. The owner reads its own area (ADR-047), so a
        # hidden claim can no longer be in the same area.
        active_claim(w,
          area: "projects",
          visibility: "role:partner",
          text: "Gamma windows have timber frames."
        )
      else
        active_claim(w, area: "building-solutions", text: "Gamma windows have timber frames.")
      end

    %{a: a, b: b, c: c}
  end

  defp merge(w, from, into) do
    {:ok, r} =
      Decide.run(w.d, "ana", %{request_id: req(), ids: [from], action: :merge, merge_into: into})

    hd(r.results)
  end

  defp refused_through_another_claim(reversed) do
    w = setup()
    %{a: a, b: b, c: c} = three(w)
    {from, to} = if reversed, do: {b, a}, else: {a, b}
    link(w, from, c)
    link(w, c, to)
    edges = db(w).edges

    result = merge(w, a, b)

    assert %{ok: false, error: %{code: :cycle, message: message}} = result
    assert message =~ "#{from} → #{c} → #{to}"
    assert claim(w, a).state == :active
    assert db(w).edges == edges
  end

  describe "merging into a claim the decider cannot see" do
    defp into(w, from, into, dry_run) do
      cmd = %{request_id: req(), ids: [from], action: :merge, merge_into: into, dry_run: dry_run}
      {:ok, r} = Decide.run(w.d, "ana", cmd)
      hd(r.results)
    end

    test "ME3 a hidden survivor is answered as one that does not exist, deciding and simulating" do
      w = setup()
      %{a: a, b: b, c: hidden} = three(w, true)
      # merging would close a cycle: nothing of the survivor is said before it is not found
      link(w, a, b)
      link(w, b, hidden)

      for dry_run <- [true, false] do
        absent = into(w, a, "claim_none", dry_run)
        assert %{ok: false, error: %{code: :not_found}} = absent

        assert into(w, a, hidden, dry_run) ==
                 put_in(absent.error.message, "Claim #{hidden} not found")
      end

      assert claim(w, a).state == :active
    end

    test "ME3 a hidden dispute given as survivor is answered as a claim that does not exist" do
      w = setup()
      %{a: a, c: hidden} = three(w, true)

      {:ok, %{dispute_id: dispute}} =
        Dispute.run(w.d, "marta", %{
          request_id: req(),
          id: hidden,
          type: :doubtful,
          reason: "Old."
        })

      for id <- [dispute, "dispute_none", "gap_none", "skillv_none"], dry_run <- [true, false] do
        assert %{error: %{code: :not_found, message: message}} = into(w, a, id, dry_run)
        assert message == "Claim #{id} not found"
      end
    end

    test "ME3 a hidden survivor that could not take a merge says nothing of its state" do
      w = setup()
      %{a: a, c: hidden} = three(w, true)
      :ok = w.d.claims.save(tx(w.d), %{claim(w, hidden) | state: :archived})

      assert %{error: %{code: :not_found}} = into(w, a, hidden, false)
    end

    test "ME3 who sees the survivor, or is named by its area, may not merge there and is told" do
      delegation = %{to: "ana", actions: ["renew"]}

      named =
        Enum.map(areas(), fn
          %{id: "projects"} = area -> put_in(area.policy.delegations, [delegation])
          area -> area
        end)

      for {opts, survivor} <- [
            {[], [area: "regulations", text: "Stairs are 1 m wide."]},
            {[areas: named],
             [area: "projects", visibility: "role:partner", text: "Gamma windows are oak."]}
          ],
          dry_run <- [true, false] do
        w = Tejente.Knowledge.Test.Fixture.setup(opts)
        a = active_claim(w, area: "building-solutions", text: "Alpha facades use wool.")
        survivor = active_claim(w, survivor)

        assert %{ok: false, error: %{code: :forbidden}} = into(w, a, survivor, dry_run)
      end
    end
  end

  describe "merge and the dependency graph" do
    test "ME1 is refused when the merged claim reaches the survivor through another claim" do
      refused_through_another_claim(false)
    end

    test "ME1 is refused when the survivor reaches the merged claim through another claim" do
      refused_through_another_claim(true)
    end

    test "ME1 is refused when a direct link hides a longer path" do
      w = setup()
      %{a: a, b: b, c: c} = three(w)
      link(w, a, b)
      link(w, a, c)
      link(w, c, b)

      assert %{ok: false, error: %{code: :cycle}} = merge(w, a, b)
    end

    test "ME2 is allowed when the only link is direct, which disappears" do
      w = setup()
      %{a: a, b: b} = three(w)
      link(w, a, b)

      assert merge(w, a, b).ok
      assert db(w).edges == []
    end

    test "ME1 does not name claims the owner cannot see" do
      w = setup()
      %{a: a, b: b, c: c} = three(w, true)
      link(w, a, c)
      link(w, c, b)

      %{error: error} = merge(w, a, b)

      assert error.message =~ "#{a} → (hidden) → #{b}"
      refute error.message =~ c
    end
  end
end
