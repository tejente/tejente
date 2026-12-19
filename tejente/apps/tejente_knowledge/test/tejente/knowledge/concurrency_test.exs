defmodule Tejente.Knowledge.ConcurrencyTest do
  # Guards for ADR-017: whatever a write decides on must be checked inside the lock.
  # `before_next_lock` reproduces a race deterministically: it runs another request after
  # the use case under test has done its reads and before it takes its locks.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Test.InMemory.{OMap, UnitOfWork}

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."
  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @question "Which supplier in Castellón?"

  defp before_next_lock(w, other), do: UnitOfWork.before_next_lock(w.env, other)

  defp two_claims(w),
    do: %{
      norm: active_claim(w, area: "regulations", text: @zone_b),
      wool: active_claim(w, area: "building-solutions", text: @wool)
    }

  defp link_of(w, from, to),
    do: Link.run(w.d, "ana", %{request_id: req(), from: from, to: to, type: :depends_on})

  defp decide(w, actor, cmd) do
    {:ok, r} = Decide.run(w.d, actor, Map.put(cmd, :request_id, req()))
    r
  end

  defp dispute(w, actor, id, reason) do
    {:ok, r} =
      Dispute.run(w.d, actor, %{request_id: req(), id: id, type: :doubtful, reason: reason})

    r
  end

  defp disputed(w) do
    %{wool: wool} = two_claims(w)
    %{dispute_id: dispute_id} = dispute(w, "pedro", wool, "6 cm on site.")
    %{wool: wool, dispute_id: dispute_id}
  end

  defp approve(w, id), do: decide(w, "ana", %{ids: [id], action: :approve})

  defp open_gap(w) do
    {:ok, %{gap_id: gap_id}} =
      ReportGap.run(w.d, "pedro", %{
        request_id: req(),
        question: @question,
        suggested_area: "building-solutions"
      })

    gap_id
  end

  defp close(w, id),
    do: decide(w, "ana", %{ids: [id], action: :close_gap, close_reason: :not_applicable})

  defp answer(w, gap_id) do
    {:ok, r} =
      Propose.run(
        w.d,
        "pedro",
        cmd(
          area: "building-solutions",
          text: "Stone supplier in Castellón: Piedras Sur.",
          resolves_gap: gap_id
        )
      )

    r
  end

  defp count_events(w, type), do: Enum.count(event_types(w), &(&1 == type))
  defp gap_of(w, id), do: OMap.get(db(w).gaps, id)

  describe "concurrent link" do
    test "LI2 two opposite links cannot create a cycle" do
      w = setup()
      %{norm: norm, wool: wool} = two_claims(w)
      before_next_lock(w, fn -> link_of(w, norm, wool) end)

      assert {:error, %{code: :cycle}} = link_of(w, wool, norm)
      assert db(w).edges == [%{from: norm, to: wool, type: :depends_on}]
    end

    test "LI2 depends_on links and merges share the graph lock" do
      w = setup()
      %{norm: norm, wool: wool} = two_claims(w)

      copy =
        active_claim(w,
          area: "building-solutions",
          text: "Facades in zone B use 8 cm of mineral wool."
        )

      UnitOfWork.record_locks(w.env)

      {:ok, _} = link_of(w, wool, norm)
      decide(w, "ana", %{ids: [copy], action: :merge, merge_into: wool})

      locks = UnitOfWork.locks(w.env)
      assert length(locks) == 2
      for areas <- locks, do: assert("_graph" in areas)
    end
  end

  describe "concurrent dispute resolution" do
    test "DI8 is resolved only once" do
      w = setup()
      %{dispute_id: dispute_id} = disputed(w)
      before_next_lock(w, fn -> approve(w, dispute_id) end)

      %{results: [result]} = approve(w, dispute_id)

      assert %{ok: false, error: %{code: :dispute_closed}} = result
      assert count_events(w, "DisputeResolved") == 1
    end

    test "DI4 keeps evidence added meanwhile and notifies its reporter" do
      w = setup()
      %{wool: wool, dispute_id: dispute_id} = disputed(w)
      before_next_lock(w, fn -> dispute(w, "marta", wool, "Photos attached.") end)

      %{results: [result]} = approve(w, dispute_id)

      assert result.ok
      stored = OMap.get(db(w).disputes, dispute_id)
      assert %{open: false, reporters: ["pedro", "marta"]} = stored
      assert length(stored.reasons) == 2

      summaries =
        w
        |> delivered("marta")
        |> Enum.flat_map(fn x -> Enum.map(x.notice.items, & &1.summary) end)

      assert Enum.any?(summaries, &(&1 =~ "dismissed"))
    end
  end

  describe "concurrent changes to a gap" do
    test "GA6 close_gap keeps whoever asked meanwhile and notifies them" do
      w = setup()
      gap_id = open_gap(w)

      before_next_lock(w, fn ->
        ReportGap.run(w.d, "marta", %{request_id: req(), question: @question})
      end)

      close(w, gap_id)

      assert %{state: :closed, requesters: ["pedro", "marta"], count: 2} = gap_of(w, gap_id)
      assert length(delivered(w, "marta")) == 1
    end

    test "GA6 a gap is closed only once" do
      w = setup()
      gap_id = open_gap(w)
      before_next_lock(w, fn -> close(w, gap_id) end)

      %{results: [result]} = close(w, gap_id)

      assert %{ok: false, error: %{code: :invalid_transition}} = result
      assert count_events(w, "GapClosed") == 1
    end

    test "GA6 close_gap does not close a gap that got a proposal meanwhile" do
      w = setup()
      gap_id = open_gap(w)
      before_next_lock(w, fn -> answer(w, gap_id) end)

      %{results: [result]} = close(w, gap_id)

      assert %{ok: false, error: %{code: :invalid_transition}} = result
      assert gap_of(w, gap_id).state == :proposed
    end

    test "GA6 a proposal cannot reopen a gap closed meanwhile" do
      w = setup()
      gap_id = open_gap(w)
      before_next_lock(w, fn -> close(w, gap_id) end)
      claims = OMap.size(db(w).claims)

      result = answer(w, gap_id)

      assert %{status: :rejected, violations: [%{code: :invalid_gap}]} = result
      assert gap_of(w, gap_id).state == :closed
      assert OMap.size(db(w).claims) == claims
    end

    test "GA6 a proposal also locks the area of the gap it resolves" do
      w = setup()
      gap_id = open_gap(w)
      UnitOfWork.record_locks(w.env)

      {:ok, _} =
        Propose.run(
          w.d,
          "marta",
          cmd(area: "projects", text: "Piedras Sur supplied Benimaclet.", resolves_gap: gap_id)
        )

      assert "building-solutions" in hd(UnitOfWork.locks(w.env))
    end
  end
end
