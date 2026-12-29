defmodule Tejente.Knowledge.Postgres.DisputeArchivedClaimTest do
  # PostgreSQL only (SPRINT-152): a dispute of an archived or merged claim over the Ecto adapters.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Disputes.Domain.Dispute, as: DisputeRecord
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause
  alias Tejente.Knowledge.Test.ClosingWorld, as: World
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  defp world do
    w = Postgres.world(actors: World.actors())
    {w, World.build(w)}
  end

  defp claim(w, id), do: w.d.claims.get(w.d.scope, id)
  defp open?(w, ids), do: w.d.disputes.get(w.d.scope, ids.dispute).open

  defp holds?(w, id, dispute), do: Enum.any?(claim(w, id).suspicion_causes, &(&1.ref == dispute))

  defp types(w, id),
    do: w.d.events.read(w.d.scope, %{stream: "claim:#{id}"}) |> Enum.map(& &1.type)

  test "DI10 no cause of the dispute stays after a merge into a claim of another area" do
    for action <- [:approve, :archive] do
      {w, ids} = world()
      base = Fixture.active_claim(w, area: "building-solutions", text: "Anchors are steel.")
      World.depend(w, ids.below_target, base)
      World.archive!(w, base)
      World.merge!(w, ids.target, ids.survivor)
      assert holds?(w, ids.below_target, ids.dispute)

      assert %{ok: true} = World.decide(w, ids.dispute, action)

      refute open?(w, ids)
      refute holds?(w, ids.below_target, ids.dispute)
      assert [%{root: ^base, origin: :archive}] = claim(w, ids.below_target).suspicion_causes
      assert claim(w, ids.other).state == :active
      assert claim(w, ids.target).merged_into == ids.survivor
    end
  end

  test "DI10 the area of a survivor that no side and no dependent is in is locked" do
    w = Postgres.world(actors: World.actors(), areas: World.areas())
    ids = World.build_far(w)
    World.depend(w, ids.far_survivor, ids.target)
    World.merge!(w, ids.target, ids.far_survivor)

    assert %{ok: true} = World.decide(w, ids.dispute, :approve)

    for key <- [:far_survivor, :far_below, :below_target] do
      refute holds?(w, ids[key], ids.dispute), "#{key}"
      assert claim(w, ids[key]).state == :active, "#{key}"
    end
  end

  test "DI9 DI10 it closes when the survivor was deleted, also what hangs in an area of its own" do
    for action <- [:approve, :archive] do
      w = Postgres.world(actors: World.actors(), areas: World.areas())
      ids = World.build_far(w)
      World.merge!(w, ids.target, ids.far_survivor)
      World.delete!(w, ids.far_survivor)
      assert holds?(w, ids.far_below, ids.dispute)

      assert %{ok: true} = World.decide(w, ids.dispute, action)

      refute open?(w, ids)

      for key <- [:far_below, :below_target, :below_other] do
        refute holds?(w, ids[key], ids.dispute), "#{action} #{key}"
        assert claim(w, ids[key]).state == :active, "#{action} #{key}"
      end
    end
  end

  test "DI10 what hung only through a deleted claim stands again, in an area no side is in" do
    for action <- [:approve, :archive] do
      w = Postgres.world(actors: World.actors(), areas: World.areas())
      ids = World.build_far(w)
      last = Fixture.active_claim(w, area: "survivors", text: "The budget counts 8 cm.")
      World.depend(w, last, ids.below_target)
      World.delete!(w, ids.below_target)
      assert holds?(w, last, ids.dispute)

      assert %{ok: true} = World.decide(w, ids.dispute, action)

      refute open?(w, ids)
      assert claim(w, last).suspicion_causes == [], "#{action}"
      assert claim(w, last).state == :active, "#{action}"
    end
  end

  test "DI9 dryRun says what deciding does, in each case, and writes nothing" do
    for {action, side} <- World.cases() do
      {w, ids} = world()
      World.apply_side(w, ids, side)
      before = w.d.events.read(w.d.scope, %{}) |> Enum.to_list()

      simulated = World.decide(w, ids.dispute, action, %{dry_run: true})
      assert w.d.events.read(w.d.scope, %{}) |> Enum.to_list() == before
      assert open?(w, ids)

      decided = World.decide(w, ids.dispute, action)
      assert decided.ok, "#{action} #{side}: #{inspect(decided)}"
      assert simulated == decided, "#{action} #{side}"
      refute open?(w, ids)
    end
  end

  test "DE27 the archive an upheld dispute confirmed answers undo_not_possible" do
    {w, ids} = world()
    World.archive!(w, ids.target)
    assert %{ok: true} = World.decide(w, ids.dispute, :archive)

    assert %{ok: false, error: %{code: :undo_not_possible}} =
             World.decide(w, ids.target, :undo)

    assert Enum.count(types(w, ids.target), &(&1 == "ClaimArchived")) == 1
  end

  # What the code before left: the dispute open, one side archived, no answer possible. Written straight to
  # the stores, the dispute without `against_previous_state`.
  test "DI9 a dispute left stuck in stored data is closed by deciding it" do
    for action <- [:approve, :archive] do
      w = Postgres.world(actors: World.actors())
      cause = SuspicionCause.new("claim_old_a", :dispute, "dispute_old")

      store(w, "claim_old_a", :archived, [])
      store(w, "claim_old_b", :disputed, [])
      store(w, "claim_old_c", :suspect, [cause])
      link = %{from: "claim_old_c", to: "claim_old_a", type: :depends_on}
      :ok = w.d.graph.add(Fixture.tx(w.d), link)

      :ok =
        w.d.disputes.save(Fixture.tx(w.d), %DisputeRecord{
          id: "dispute_old",
          claim: "claim_old_a",
          against: "claim_old_b",
          type: :contradiction,
          previous_state: :active,
          reasons: ["They do not agree."],
          reporters: ["pedro"],
          escalates_at: ~U[2026-12-01 10:00:00Z]
        })

      assert %{ok: true} = World.decide(w, "dispute_old", action)

      refute w.d.disputes.get(w.d.scope, "dispute_old").open
      assert claim(w, "claim_old_a").state == :archived
      assert claim(w, "claim_old_b").state == :active
      assert %{state: :active, suspicion_causes: []} = claim(w, "claim_old_c")
    end
  end

  defp store(w, id, state, causes) do
    claim = %Claim{
      id: id,
      area: "building-solutions",
      owner: "role:site-manager",
      text: "Stored before: #{id}.",
      visibility: "internal",
      source: %{location: "drive://old.pdf", excerpt: "Stored before.", official: false},
      author: "pedro",
      state: state,
      suspicion_causes: causes
    }

    :ok = w.d.uow.in_area(w.d.scope, claim.area, &w.d.claims.save(&1, claim))
  end
end
