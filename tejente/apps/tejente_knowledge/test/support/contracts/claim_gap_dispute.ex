defmodule Tejente.Knowledge.Test.Contracts.ClaimGapDisputeContract do
  @moduledoc false

  import ExUnit.Assertions
  import Tejente.Knowledge.Test.Contracts.Helpers

  alias Tejente.Knowledge.Shared.Domain.SuspicionCause

  @doc "TH4: `claim_1` goes from one area to another and comes back; `claim_2` stays."
  def assert_moved_claim(a) do
    save_claims(a, [claim("claim_1"), claim("claim_2")])
    a.advance_days.(2)
    save_claims(a, [claim("claim_1", area: "projects", version: 2)])
    a.advance_days.(2)
    save_claims(a, [claim("claim_1", version: 3)])

    at = fn area, day ->
      a.d.scope |> a.d.claims.list_at(area, day) |> Enum.map(&{&1.id, &1.version})
    end

    assert at.("regulations", day(11)) == [{"claim_1", 1}, {"claim_2", 1}]
    assert at.("projects", day(11)) == []
    assert at.("regulations", day(13)) == [{"claim_2", 1}]
    assert at.("projects", day(13)) == [{"claim_1", 2}]
    assert at.("regulations", day(15)) == [{"claim_1", 3}, {"claim_2", 1}]
    assert at.("projects", day(15)) == []
  end

  @doc "PF1: what the counters of the nav read of claims and gaps, without loading the rest."
  def assert_light_reads(a) do
    save_claims(a, [
      claim("claim_1", valid_until: day(20)),
      claim("claim_2", valid_until: day(21)),
      claim("claim_3"),
      claim("claim_4", state: :expired),
      claim("claim_5", valid_until: day(1), area: "projects")
    ])

    ended = &ids(a.d.claims.list(a.d.scope, Map.put(&1, :ended_by, day(20))))
    assert ended.(%{}) == ["claim_1", "claim_4", "claim_5"]
    assert ended.(%{area: "regulations", states: [:active]}) == ["claim_1"]
    assert a.d.claims.ids(a.d.scope, [:active]) == ["claim_1", "claim_2", "claim_3", "claim_5"]
    assert a.d.claims.ids(a.d.scope, [:expired, :archived]) == ["claim_4"]

    gaps = [
      gap("gap_1", origin: :declared),
      gap("gap_2"),
      gap("gap_3", state: :predicted, kind: :predicted),
      gap("gap_4", state: :closed),
      gap("gap_5", area: "projects"),
      gap("gap_6", area: nil)
    ]

    write(a, fn tx -> for g <- gaps, do: :ok = a.d.gaps.save(tx, g) end)

    count = &a.d.gaps.count_by_area(a.d.scope, &1, [:open, :predicted])

    assert count.(["regulations", "building"]) == [
             %{area: "regulations", state: :open, count: 2, declared: 1},
             %{area: "regulations", state: :predicted, count: 1, declared: 0}
           ]

    assert count.([]) == []

    light = a.d.gaps.list(a.d.scope, %{area: "projects", vector: false})
    assert light == [%{gap("gap_5", area: "projects") | vector: nil}]
    assert [%{vector: [1, 0]}] = a.d.gaps.list(a.d.scope, %{area: "projects"})
  end

  @doc "ST1 DI10: `list` with `dispute`, the claims that hold a cause of it."
  def assert_doubted_claims(a) do
    cause = &SuspicionCause.new(&1, &2, &3)

    save_claims(a, [
      claim("claim_1", suspicion_causes: [cause.("claim_0", :dispute, "disp_1")]),
      claim("claim_2", suspicion_causes: [cause.("claim_0", :dispute, "disp_2")]),
      claim("claim_3", suspicion_causes: [cause.("claim_0", :change, "disp_1")]),
      claim("claim_4"),
      # origin and reference of the same cause, not one of each
      claim("claim_5",
        suspicion_causes: [
          cause.("claim_0", :dispute, "disp_2"),
          cause.("claim_0", :change, "disp_1")
        ]
      ),
      claim("claim_6",
        state: :archived,
        suspicion_causes: [
          cause.("claim_8", :change, "v2"),
          cause.("claim_0", :dispute, "disp_1")
        ]
      )
    ])

    list = &ids(a.d.claims.list(a.d.scope, &1))
    assert list.(%{dispute: "disp_1"}) == ["claim_1", "claim_6"]
    assert list.(%{dispute: "disp_1", states: [:archived]}) == ["claim_6"]
    assert list.(%{dispute: "disp"}) == []
  end

  @doc "ST1: a claim as it was at each moment, and the claims of an area."
  def assert_kept(a) do
    save_claims(a, [claim("claim_1"), claim("claim_2", area: "projects")])
    a.advance_days.(2)
    save_claims(a, [claim("claim_1", version: 2)])

    assert a.d.claims.get_at(a.d.scope, "claim_1", day(11)).version == 1
    assert a.d.claims.get_at(a.d.scope, "claim_1", day(12)).version == 2
    assert a.d.claims.get_at(a.d.scope, "claim_1", day(9)) == nil

    assert Enum.map(
             a.d.claims.list_at(a.d.scope, "regulations", day(11)),
             &{&1.id, &1.version}
           ) ==
             [{"claim_1", 1}]

    assert Enum.map(a.d.claims.list_at(a.d.scope, "regulations", day(13)), & &1.version) ==
             [2]
  end

  @doc "PF15: `find_open_involving_any/2`."
  def assert_disputes_at_once(a) do
    write(a, fn tx ->
      :ok = a.d.disputes.save(tx, dispute("dispute_3", claim: "claim_5"))
      :ok = a.d.disputes.save(tx, dispute("dispute_1", against: "claim_2"))
      :ok = a.d.disputes.save(tx, dispute("dispute_2", claim: "claim_3"))
      :ok = a.d.disputes.save(tx, dispute("dispute_4", claim: "claim_2", open: false))

      assert ids(a.d.disputes.find_open_involving_any(tx, ["claim_2"])) == ["dispute_1"]
    end)

    many = &ids(a.d.disputes.find_open_involving_any(a.d.scope, &1))
    assert many.(["claim_3", "claim_2", "claim_5", "nope"]) == ~w(dispute_3 dispute_1 dispute_2)
    assert many.(["claim_1", "claim_2"]) == ["dispute_1"]
    assert many.([]) == []
    assert a.d.disputes.find_open_involving_any(other_scope(a), ["claim_2"]) == []
  end

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.ClaimGapDisputeContract,
        only: [
          assert_disputes_at_once: 1,
          assert_doubted_claims: 1,
          assert_kept: 1,
          assert_light_reads: 1,
          assert_moved_claim: 1
        ]

      import Tejente.Knowledge.Test.Contracts.Helpers

      alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims, Propose}
      alias Tejente.Knowledge.Disputes.Application.{Dispute, EscalateDisputes}
      alias Tejente.Knowledge.Gaps.Application.ReportGap
      alias Tejente.Knowledge.Graph.Application.Link
      alias Tejente.Knowledge.History.Application.{History, Trace}
      alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
      alias Tejente.Knowledge.Search.Application.{CheckEmbeddingModel, Explore, Search}
      alias Tejente.Knowledge.Shared.Domain.{DomainError, SuspicionCause, TargetKind}
      alias Tejente.Knowledge.Subscriptions.Application.{ListAreas, PurgeSubscriptions, Subscribe}
      alias Tejente.Knowledge.Test.Contracts.Scenario
      alias Tejente.Knowledge.Test.InMemory.ScriptedLlm

      describe "ClaimStore" do
        test "ST1 returns what was saved, with its dates" do
          a = adapters()

          c =
            claim("claim_1",
              valid_until: day(30),
              suspicion_causes: [SuspicionCause.new("claim_0", :change, "v2")]
            )

          save_claims(a, [c])
          assert a.d.claims.get(a.d.scope, "claim_1") == c
          assert a.d.claims.get(a.d.scope, "claim_9") == nil
        end

        test "ST1 reads its own writes inside a transaction" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.claims.save(tx, claim("claim_1"))
            assert a.d.claims.get(tx, "claim_1").id == "claim_1"
            assert ids(a.d.claims.get_many(tx, ["claim_1"])) == ["claim_1"]
            assert ids(a.d.claims.list(tx, %{})) == ["claim_1"]
          end)
        end

        test "ST1 getMany follows the order of the ids and skips unknown ones" do
          a = adapters()
          save_claims(a, [claim("claim_1"), claim("claim_2")])

          assert ids(a.d.claims.get_many(a.d.scope, ["claim_2", "claim_9", "claim_1"])) ==
                   ["claim_2", "claim_1"]

          assert a.d.claims.get_many(a.d.scope, []) == []
        end

        test "ST1 lists in the order claims were first saved, filtered" do
          a = adapters()

          save_claims(a, [
            claim("claim_1", valid_until: day(15)),
            claim("claim_2", area: "projects", state: :proposed),
            claim("claim_3", source: %{claim("x").source | location: "drive://b.pdf"})
          ])

          save_claims(a, [claim("claim_1", valid_until: day(15), version: 2)])
          list = &ids(a.d.claims.list(a.d.scope, &1))

          assert list.(%{}) == ["claim_1", "claim_2", "claim_3"]
          assert list.(%{area: "projects"}) == ["claim_2"]
          assert list.(%{states: [:active]}) == ["claim_1", "claim_3"]
          assert list.(%{expiring_before: day(16)}) == ["claim_1"]
          assert list.(%{expiring_before: day(15)}) == []
          assert list.(%{source_location: "drive://b.pdf"}) == ["claim_3"]
        end

        test "ST1 DI10 lists the claims that hold a cause of one dispute",
          do: assert_doubted_claims(adapters())

        test "ST1 keeps how every claim was at each moment", do: assert_kept(adapters())

        test "TH4 a claim that moved is, at each moment, only in the area it was in",
          do: assert_moved_claim(adapters())

        test "ST1 the last of several saves at the same moment wins" do
          a = adapters()
          save_claims(a, [claim("claim_1"), claim("claim_1", version: 2)])
          now = a.d.clock.now(a.d.scope)
          assert a.d.claims.get_at(a.d.scope, "claim_1", now).version == 2
          assert Enum.map(a.d.claims.list_at(a.d.scope, "regulations", now), & &1.version) == [2]
        end
      end

      describe "GapStore" do
        test "PF1 counts and lists what the counters need without loading the rest",
          do: assert_light_reads(adapters())

        test "ST1 saves, replaces and filters gaps" do
          a = adapters()
          gap_2 = gap("gap_2", area: nil, state: :proposed, proposal: "claim_1")

          write(a, fn tx ->
            :ok = a.d.gaps.save(tx, gap("gap_1"))
            :ok = a.d.gaps.save(tx, gap_2)
            :ok = a.d.gaps.save(tx, gap("gap_1", count: 2))
            assert a.d.gaps.get(tx, "gap_1").count == 2
          end)

          list = &ids(a.d.gaps.list(a.d.scope, &1))
          assert list.(%{}) == ["gap_1", "gap_2"]
          assert list.(%{area: "regulations"}) == ["gap_1"]
          assert list.(%{states: [:proposed], proposal: "claim_1"}) == ["gap_2"]
          assert a.d.gaps.get(a.d.scope, "gap_2") == gap_2
          assert a.d.gaps.get(a.d.scope, "gap_9") == nil
        end
      end

      describe "DisputeStore" do
        test "PF15 finds the open disputes of several claims at once, in creation order",
          do: assert_disputes_at_once(adapters())

        test "ST1 finds open disputes by either claim and those past their deadline" do
          a = adapters()
          dispute_2 = dispute("dispute_2", claim: "claim_3", escalates_at: day(12))

          write(a, fn tx ->
            :ok = a.d.disputes.save(tx, dispute("dispute_1", against: "claim_2"))
            :ok = a.d.disputes.save(tx, dispute_2)

            :ok =
              a.d.disputes.save(
                tx,
                dispute("dispute_3", claim: "claim_2", open: false, escalates_at: day(1))
              )

            assert ids(a.d.disputes.find_open_involving(tx, "claim_2")) == ["dispute_1"]
          end)

          assert ids(a.d.disputes.find_open_involving(a.d.scope, "claim_1")) == ["dispute_1"]
          assert ids(a.d.disputes.list_due(a.d.scope, day(12))) == ["dispute_2"]
          assert a.d.disputes.get(a.d.scope, "dispute_2") == dispute_2
        end
      end
    end
  end
end
