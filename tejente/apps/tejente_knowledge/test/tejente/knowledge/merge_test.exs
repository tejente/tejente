defmodule Tejente.Knowledge.MergeTest do
  # Guards for ADR-018: merging two claims never creates a depends_on cycle (invariant 8).
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide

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
