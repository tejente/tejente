defmodule Tejente.Knowledge.Postgres.ConcurrencyTest do
  # PostgreSQL only: requests that really run at the same time, on separate connections,
  # plus CC3.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Test.Contracts.Scenario
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    %{s: Scenario.new(Postgres.empty_stores())}
  end

  defp times(n, fun),
    do: 0..(n - 1) |> Enum.map(&Task.async(fn -> fun.(&1) end)) |> Task.await_many()

  defp both(first, second), do: Task.await_many([Task.async(first), Task.async(second)])

  defp count(s, type), do: s |> Scenario.events() |> Enum.count(&(&1 == type))

  defp propose!(s, actor, cmd) do
    {:ok, r} = Propose.run(s.d, actor, cmd)
    r
  end

  test "LI2 opposite links never create a cycle", %{s: s} do
    for round <- 0..7 do
      a = Scenario.publish(s, "regulations", "Rule number #{round} for roofs.")
      b = Scenario.publish(s, "building", "Solution number #{round} for walls.")
      link = &Link.run(s.d, "ana", %{request_id: req(), from: &1, to: &2, type: :depends_on})

      outcomes = both(fn -> link.(a, b) end, fn -> link.(b, a) end)

      assert [{:error, %{code: :cycle}}, {:ok, _}] = Enum.sort_by(outcomes, &elem(&1, 0))
    end
  end

  test "CC2 a proposal is approved once", %{s: s} do
    %{claim_id: id} = propose!(s, "pedro", Scenario.proposal("building", Scenario.wool()))

    results = times(5, fn _ -> Scenario.decide_on(s, "ana", id, :approve) end)

    assert Enum.count(results, & &1.ok) == 1

    assert for(%{ok: false} = r <- results, do: r.error.code) ==
             List.duplicate(:invalid_transition, 4)

    assert count(s, "ClaimPublished") == 1
  end

  test "CC2 two approved changes of one claim give two versions", %{s: s} do
    wool = Scenario.publish(s, "building", Scenario.wool())

    changes =
      for i <- 0..1 do
        text = "Facades use #{9 + i} cm of wool."
        propose!(s, "pedro", Scenario.proposal("building", text, type: :change, about: wool))
      end

    results =
      Enum.map(
        changes,
        &Task.async(fn -> Scenario.decide_on(s, "ana", &1.claim_id, :approve) end)
      )

    assert results |> Task.await_many() |> Enum.all?(& &1.ok)
    assert s.d.claims.get(s.d.scope, wool).version == 3
  end

  test "CC2 a repeated requestId has effects once", %{s: s} do
    cmd = Scenario.proposal("building", Scenario.wool())

    outcomes = times(3, fn _ -> Propose.run(s.d, "pedro", cmd) end)

    for outcome <- outcomes do
      assert match?({:ok, _}, outcome) or match?({:error, %{code: :duplicate_request}}, outcome)
    end

    assert length(s.d.claims.list(s.d.scope, %{})) == 1
  end

  test "CC2 a dispute is resolved once", %{s: s} do
    wool = Scenario.publish(s, "building", Scenario.wool())

    {:ok, %{dispute_id: dispute_id}} =
      Dispute.run(s.d, "pedro", %{request_id: req(), id: wool, type: :doubtful, reason: "6 cm"})

    results = times(4, fn _ -> Scenario.decide_on(s, "ana", dispute_id, :approve) end)

    assert Enum.count(results, & &1.ok) == 1
    assert count(s, "DisputeResolved") == 1
  end

  test "CC2 a gap keeps everybody who asks at once", %{s: s} do
    question = "Which stone supplier in Castellón?"

    {:ok, %{gap_id: gap_id}} =
      ReportGap.run(s.d, "pedro", %{
        request_id: req(),
        question: question,
        suggested_area: "building"
      })

    for who <- ["luis", "ana", "marta", "eva"] do
      Task.async(fn ->
        ReportGap.run(s.d, who, %{request_id: req(), question: question})
      end)
    end
    |> Task.await_many()

    assert s.d.gaps.get(s.d.scope, gap_id).count == 5
  end

  test "CC2 a gap resolved from another area keeps who asks meanwhile", %{s: s} do
    for round <- 0..7 do
      question = "Who supplied project number #{round}?"

      {:ok, %{gap_id: gap_id}} =
        ReportGap.run(s.d, "pedro", %{
          request_id: req(),
          question: question,
          suggested_area: "building"
        })

      proposed =
        propose!(
          s,
          "pedro",
          Scenario.proposal("regulations", "Supplier record #{round}.", resolves_gap: gap_id)
        )

      both(
        fn ->
          Decide.run(s.d, "luis", %{request_id: req(), ids: [proposed.claim_id], action: :approve})
        end,
        fn -> ReportGap.run(s.d, "marta", %{request_id: req(), question: question}) end
      )

      assert s.d.gaps.get(s.d.scope, gap_id).state == :resolved

      # Either marta joined before the resolution, or the question arrived after it and opened a new gap.
      asked =
        s.d.gaps.list(s.d.scope, %{})
        |> Enum.filter(&(&1.question == question))
        |> Enum.flat_map(& &1.requesters)

      assert Enum.sort(asked) == ["marta", "pedro"]
    end
  end

  test "BG2 two schedulers expire a claim once", %{s: s} do
    Scenario.publish(s, "regulations", Scenario.norm())
    Scenario.advance_days(s, 200)

    [{:ok, x}, {:ok, y}] = both(fn -> ExpireClaims.run(s.d) end, fn -> ExpireClaims.run(s.d) end)

    assert length(x.expired) + length(y.expired) == 1
  end

  test "CC2 cross-area cascades and writes at the same time do not deadlock", %{s: s} do
    norm = Scenario.publish(s, "regulations", Scenario.norm())

    dependents =
      for i <- 0..5 do
        area = if rem(i, 2) == 1, do: "building", else: "projects"
        id = Scenario.publish(s, area, "Dependent number #{i} of zone B.")

        {:ok, _} =
          Link.run(s.d, "ana", %{request_id: req(), from: id, to: norm, type: :depends_on})

        {id, if(rem(i, 2) == 1, do: "ana", else: "marta")}
      end

    renewals = [{norm, "luis"} | dependents]

    renewed =
      Enum.map(renewals, fn {id, who} ->
        Task.async(fn -> Scenario.decide_on(s, who, id, :renew) end)
      end)

    disputed =
      Task.async(fn ->
        Dispute.run(s.d, "pedro", %{request_id: req(), id: norm, type: :doubtful, reason: "?"})
      end)

    [_norm_result | dependent_results] = Task.await_many(renewed)
    Task.await(disputed)

    # `renew` of a claim disputed meanwhile is refused; nothing else may fail.
    assert Enum.all?(dependent_results, & &1.ok)

    for {id, _who} <- dependents,
        do: assert(s.d.claims.get(s.d.scope, id).state in [:suspect, :active])
  end

  test "CC3 a proposal waits for the writer of its area, and only for it", %{s: s} do
    parent = self()

    holder =
      Task.async(fn ->
        s.d.uow.in_area(s.d.scope, "projects", fn _tx ->
          send(parent, :locked)
          Process.sleep(300)
        end)
      end)

    assert_receive :locked

    other_area = elapsed(fn -> Scenario.publish(s, "building", Scenario.wool()) end)

    same_area =
      elapsed(fn -> propose!(s, "marta", Scenario.proposal("projects", "Site minutes.")) end)

    Task.await(holder)

    assert other_area < 200
    assert same_area >= 150
  end

  defp elapsed(fun) do
    started = System.monotonic_time(:millisecond)
    fun.()
    System.monotonic_time(:millisecond) - started
  end
end
