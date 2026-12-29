defmodule Tejente.Knowledge.DisputeArchivedClaimTest do
  # SPRINT-152: a dispute can be closed when one of its claims was archived or merged meanwhile.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Undo}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.History.Application.{CatchUp, History, ListActivity}
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause
  alias Tejente.Knowledge.Test.ClosingWorld, as: World
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Clock, EventStore, OMap, UnitOfWork}

  # the in-memory event store, keeping what each read asked for
  defmodule ReadSpy do
    @moduledoc false
    def read(scope, filter) do
      Process.put(__MODULE__, [filter | reads()])
      EventStore.read(scope, filter)
    end

    def reads, do: Process.get(__MODULE__, [])
  end

  defp world(opts \\ []) do
    w = Fixture.setup(Keyword.merge([actors: World.actors()], opts))
    {w, World.build(w)}
  end

  defp stood(w, id), do: claim(w, id).state
  defp open?(w, ids), do: dispute_of(w, ids).open
  defp dispute_of(w, ids), do: OMap.get(db(w).disputes, ids.dispute)

  defp of_dispute(w, ids) do
    for %{id: id} = c <- OMap.values(db(w).claims),
        Enum.any?(c.suspicion_causes, &(&1.ref == ids.dispute)),
        do: id
  end

  defp events_of(w, id, type),
    do: Enum.filter(db(w).events, &(&1.stream == "claim:#{id}" and &1.type == type))

  defp close(w, ids, action), do: World.decide(w, ids.dispute, action)

  # the state of `{target, other}` after closing, by what happened to them and the answer given
  defp expected(:approve, :disputed_archived), do: {:archived, :active}
  defp expected(:approve, :other_archived), do: {:active, :archived}
  defp expected(:approve, :both_archived), do: {:archived, :archived}
  defp expected(:approve, :disputed_merged), do: {:archived, :active}
  defp expected(:archive, :disputed_archived), do: {:archived, :active}
  defp expected(:archive, :other_archived), do: {:archived, :archived}
  defp expected(:archive, :both_archived), do: {:archived, :archived}
  defp expected(:archive, :disputed_merged), do: {:archived, :active}

  describe "closing a dispute of an archived or merged claim" do
    for {action, side} <- World.cases() do
      @action action
      @side side
      test "DI9 #{action} with #{side} closes it and leaves each claim as it must be" do
        {w, ids} = world()
        World.apply_side(w, ids, @side)
        assert open?(w, ids)
        archived = length(events_of(w, ids.target, "ClaimArchived"))

        assert %{ok: true} = close(w, ids, @action)

        refute open?(w, ids)
        assert {stood(w, ids.target), stood(w, ids.other)} == expected(@action, @side)
        assert of_dispute(w, ids) == []

        # an archived or merged claim is not archived again
        twice = if @action == :archive and @side == :other_archived, do: 1, else: 0
        assert length(events_of(w, ids.target, "ClaimArchived")) == archived + twice
      end
    end

    test "DI9 a merged claim stays merged into its survivor" do
      for action <- [:approve, :archive] do
        {w, ids} = world()
        World.merge!(w, ids.target, ids.survivor)
        assert %{ok: true} = close(w, ids, action)
        assert claim(w, ids.target).merged_into == ids.survivor
        assert stood(w, ids.survivor) == :active
      end
    end

    test "DI10 the causes leave the dependents a merge moved, and the other causes stay" do
      for action <- [:approve, :archive], side <- [:target, :other] do
        {w, ids} = world()
        below = if side == :target, do: ids.below_target, else: ids.below_other

        base = active_claim(w, area: "building-solutions", text: "Anchors are stainless.")
        World.depend(w, below, base)
        World.archive!(w, base)

        World.merge!(w, ids[side], ids.survivor)
        assert below in of_dispute(w, ids)

        assert %{ok: true} = close(w, ids, action)

        assert of_dispute(w, ids) == [], "#{action} #{side}"

        kept = Enum.map(claim(w, below).suspicion_causes, &{&1.root, &1.origin})
        assert {base, :archive} in kept
        assert stood(w, below) == :suspect
      end
    end

    test "DI10 they also leave a survivor that carried them and what hangs from a chain of merges" do
      {w, ids} = world()
      # the survivor depended on the disputed claim before the dispute, so it holds its cause
      last = active_claim(w, area: "projects", text: "Facades are insulated.")
      World.depend(w, ids.survivor, ids.target)
      assert ids.survivor in of_dispute(w, ids)

      World.merge!(w, ids.target, ids.survivor)
      World.merge!(w, ids.survivor, last)

      extra = SuspicionCause.new("claim_gone", :change, "v2")
      stored = claim(w, ids.survivor)

      :ok =
        w.d.claims.save(tx(w.d), %{stored | suspicion_causes: stored.suspicion_causes ++ [extra]})

      assert %{ok: true, effects: effects} = close(w, ids, :approve)
      assert of_dispute(w, ids) == []
      assert claim(w, ids.survivor).suspicion_causes == [extra]
      assert "#{ids.below_target} cause removed" in effects
    end

    test "DI9 DI10 it closes when the survivor was deleted with its entity, and leaves no doubt behind" do
      for action <- [:approve, :archive], side <- [:target, :other] do
        {w, ids} = world()
        below = if side == :target, do: ids.below_target, else: ids.below_other
        World.merge!(w, ids[side], ids.survivor)
        World.delete!(w, ids.survivor)
        assert below in of_dispute(w, ids)

        simulated = World.decide(w, ids.dispute, action, %{dry_run: true})
        assert open?(w, ids)
        assert %{ok: true, effects: effects} = decided = close(w, ids, action)

        assert simulated == decided, "#{action} #{side}"
        refute open?(w, ids)
        assert of_dispute(w, ids) == [], "#{action} #{side}"
        assert stood(w, below) == :active, "#{action} #{side}"
        # upholding against a live claim does not name what is freed of the other side (ADR-140)
        if {action, side} != {:archive, :other}, do: assert("#{below} cause removed" in effects)
        assert claim(w, ids[side]).state == :archived
      end
    end

    test "DI10 a deleted claim in the middle of a chain of merges does not keep the doubt after it" do
      {w, ids} = world()
      last = active_claim(w, area: "projects", text: "Facades are insulated.")
      World.merge!(w, ids.target, ids.survivor)
      World.merge!(w, ids.survivor, last)
      World.delete!(w, ids.survivor)

      other = SuspicionCause.new("claim_gone", :change, "v2")
      stored = claim(w, ids.below_target)
      causes = stored.suspicion_causes ++ [other]
      :ok = w.d.claims.save(tx(w.d), %{stored | suspicion_causes: causes})

      assert %{ok: true} = close(w, ids, :approve)
      assert of_dispute(w, ids) == []
      assert claim(w, ids.below_target).suspicion_causes == [other]
    end

    test "DI10 a claim that depended only through one deleted, or merged into one deleted, stands again" do
      for action <- [:approve, :archive], gone <- [:deleted, :merged_into_deleted] do
        {w, ids} = world()
        last = active_claim(w, area: "projects", text: "The Ruzafa budget counts 8 cm.")
        World.depend(w, last, ids.below_target)
        assert last in of_dispute(w, ids)

        if gone == :merged_into_deleted do
          World.merge!(w, ids.below_target, ids.survivor)
          World.delete!(w, ids.survivor)
        else
          World.delete!(w, ids.below_target)
        end

        assert last in of_dispute(w, ids)
        simulated = World.decide(w, ids.dispute, action, %{dry_run: true})
        assert last in of_dispute(w, ids)
        assert %{ok: true, effects: effects} = decided = close(w, ids, action)

        assert simulated == decided, "#{action} #{gone}"
        assert of_dispute(w, ids) == [], "#{action} #{gone}"
        assert stood(w, last) == :active, "#{action} #{gone}"
        assert claim(w, last).suspicion_causes == []
        if action == :approve, do: assert("#{last} cause removed" in effects)
      end
    end

    test "DI10 the causes of another open dispute stay" do
      {w, ids} = world()
      World.delete!(w, ids.below_other)

      {:ok, %{dispute_id: second}} =
        Dispute.run(w.d, "pedro", %{
          request_id: req(),
          id: ids.survivor,
          type: :doubtful,
          reason: "It may be old."
        })

      World.depend(w, ids.below_target, ids.survivor)
      assert %{ok: true} = close(w, ids, :approve)
      assert [%{origin: :dispute, ref: ^second}] = claim(w, ids.below_target).suspicion_causes
      assert stood(w, ids.below_target) == :suspect
    end

    test "DI10 a live survivor loses the cause and stands again" do
      {w, ids} = world()
      World.depend(w, ids.survivor, ids.target)
      World.merge!(w, ids.target, ids.survivor)
      assert stood(w, ids.survivor) == :suspect

      assert %{ok: true, effects: effects} = close(w, ids, :archive)
      assert of_dispute(w, ids) == []
      assert stood(w, ids.survivor) == :active
      assert "#{ids.survivor} cause removed" in effects
    end

    test "DI9 archive, undo the archive, then close: it ends as it does without them" do
      for action <- [:approve, :archive], side <- [:target, :other] do
        {w, ids} = world()
        {plain, plain_ids} = world()
        World.archive!(w, ids[side])
        World.decide!(w, ids[side], :undo)
        assert stood(w, ids[side]) == :disputed

        assert %{ok: true} = close(w, ids, action)
        assert %{ok: true} = close(plain, plain_ids, action)

        for key <- [:target, :other, :below_target, :below_other] do
          assert stood(w, ids[key]) == stood(plain, plain_ids[key]), "#{action} #{side} #{key}"
        end

        assert of_dispute(w, ids) == []
      end
    end

    test "DI9 an archive undone after the dismissal brings the claim back undisputed" do
      for side <- [:target, :other] do
        {w, ids} = world()
        # one side depends on the other, so the archived claim holds a cause of the dispute
        World.depend(w, ids.target, ids.other)
        World.archive!(w, ids[side])

        assert %{ok: true} = close(w, ids, :approve)
        World.decide!(w, ids[side], :undo)

        assert claim(w, ids[side]).state == :active, "#{side}"
        assert claim(w, ids[side]).suspicion_causes == []
        assert of_dispute(w, ids) == []
      end
    end

    test "DI9 the effects name only what changed and the decider sees" do
      w = Fixture.setup(actors: World.actors())
      ids = World.build(w)

      secret =
        active_claim(w,
          area: "projects",
          text: "Client budget.",
          visibility: "role:auditor"
        )

      :ok = w.d.graph.add(tx(w.d), %{from: secret, to: ids.target, type: :depends_on})
      stored = claim(w, secret)
      cause = SuspicionCause.new(ids.target, :dispute, ids.dispute)

      :ok =
        w.d.claims.save(tx(w.d), %{stored | state: :suspect, suspicion_causes: [cause]})

      World.archive!(w, ids.target)
      World.archive!(w, ids.other)

      # ana owns the area of the disputed claim: she decides, and does not see the budget
      {:ok, %{results: [%{ok: true, effects: effects, by_area: by_area}]}} =
        Decide.run(w.d, "ana", %{
          request_id: req(),
          ids: [ids.dispute],
          action: :archive,
          reason: "Looked at."
        })

      assert Enum.sort(effects) ==
               Enum.sort([
                 "#{ids.dispute} upheld",
                 "#{ids.below_target} cause removed",
                 "#{ids.below_other} cause removed"
               ])

      assert by_area == [%{area: "projects", claims: 2}]
      # hidden, and freed of the dispute all the same
      refute secret in of_dispute(w, ids)
    end

    test "DI9 dryRun says what deciding does, in each case, and writes nothing" do
      for {action, side} <- World.cases() do
        {w, ids} = world()
        World.apply_side(w, ids, side)
        before = w.d.scope |> Tejente.Knowledge.Test.InMemory.Env.net() |> Map.delete(:usage)

        simulated = World.decide(w, ids.dispute, action, %{dry_run: true})

        assert before ==
                 w.d.scope |> Tejente.Knowledge.Test.InMemory.Env.net() |> Map.delete(:usage),
               "#{action} #{side}"

        decided = close(w, ids, action)
        assert decided.ok, inspect(decided)
        assert simulated == decided, "#{action} #{side}"
      end
    end

    test "CH19 the claim that comes back is told with the reason of the dismissal" do
      {w, ids} = world(now: ~U[2026-12-01 10:00:00Z])
      World.archive!(w, ids.target)
      Clock.advance_days(w.env, 1)
      since = Clock.now(w.d.scope)
      Clock.advance_days(w.env, 1)
      assert %{ok: true} = close(w, ids, :approve)

      {:ok, %{top: top}} = CatchUp.run(w.d, "boss", %{since: since})
      other = ids.other

      assert %{change: :valid_again, reason: "Looked at."} = Enum.find(top, &(&1.id == other))
      refute Enum.any?(top, &(&1.id == ids.target))
    end
  end

  describe "the locks of the areas of the survivors" do
    defp far do
      w = Fixture.setup(actors: World.actors(), areas: World.areas())
      {w, World.build_far(w)}
    end

    defp freed?(w, ids) do
      assert of_dispute(w, ids) == []

      for key <- [:below_target, :far_below],
          do: assert(stood(w, ids[key]) == :active, "#{key}")

      assert stood(w, ids.far_survivor) == :active
    end

    test "DI10 the area of a survivor that no side and no dependent is in is locked" do
      {w, ids} = far()
      World.depend(w, ids.far_survivor, ids.target)
      World.merge!(w, ids.target, ids.far_survivor)
      assert stood(w, ids.far_survivor) == :suspect
      UnitOfWork.record_locks(w.env)

      assert %{ok: true} = close(w, ids, :approve)

      assert "survivors" in List.last(UnitOfWork.locks(w.env))
      freed?(w, ids)
    end

    test "DI10 a merge between the look and the locks starts again with the survivor's area" do
      for action <- [:approve, :archive] do
        # nothing of the survivor is locked through what depends on a side
        {w, ids} = far()

        UnitOfWork.before_next_lock(w.env, fn ->
          # it takes the doubt into an area that the first look did not see
          World.depend(w, ids.far_survivor, ids.target)
          World.merge!(w, ids.target, ids.far_survivor)
          # from here on, only what closing the dispute locks
          UnitOfWork.record_locks(w.env)
        end)

        assert %{ok: true} = close(w, ids, action)

        assert claim(w, ids.target).merged_into == ids.far_survivor
        assert Enum.any?(UnitOfWork.locks(w.env), &("survivors" in &1)), "#{action}"
        freed?(w, ids)
      end
    end
  end

  describe "what is told of it" do
    test "DI9 the history of the claim and Actividad show the resolution" do
      for {action, outcome} <- [approve: :dismissed, archive: :upheld] do
        {w, ids} = world()
        World.archive!(w, ids.target)
        assert %{ok: true} = close(w, ids, action)

        {:ok, %{entries: entries}} = History.run(w.d, "boss", %{id: ids.target})
        assert Enum.any?(entries, &(&1.summary == "dispute #{outcome}: Looked at."))

        {:ok, %{items: items}} = ListActivity.run(w.d, "boss", %{scope: :network})
        assert Enum.any?(items, &(&1.verb == :resolved and &1.info[:outcome] == outcome))
        refute Enum.any?(items, &(&1.verb == :disputed and &1.result == :pending))
      end
    end
  end

  describe "undo after an upheld dispute" do
    defp undo(w, id), do: World.decide(w, id, :undo)

    defp available(w, id) do
      {:ok, found} = Undo.available(w.d, "boss", %{id: id})
      found
    end

    test "DE27 an archive that an upheld dispute confirmed is not undone" do
      {w, ids} = world()
      World.archive!(w, ids.target)
      assert %{kind: :archive} = available(w, ids.target)

      assert %{ok: true} = close(w, ids, :archive)

      assert %{ok: false, error: %{code: :undo_not_possible, message: message}} =
               undo(w, ids.target)

      assert message =~ "upholding a dispute"
      assert available(w, ids.target) == nil
      assert stood(w, ids.target) == :archived
    end

    test "DE27 the resolution is looked for in the streams of the claim's disputes alone" do
      {w, ids} = world()
      World.archive!(w, ids.target)
      assert %{ok: true} = close(w, ids, :approve)
      spied = put_in(w.d.events, ReadSpy)

      assert %{kind: :archive} = available(spied, ids.target)

      assert ReadSpy.reads() != []
      assert Enum.all?(ReadSpy.reads(), &is_binary(&1[:stream])), inspect(ReadSpy.reads())
    end

    test "DE27 after seven days it answers that the time ran out, without looking further" do
      {w, ids} = world()
      World.archive!(w, ids.target)
      assert %{ok: true} = close(w, ids, :archive)
      Clock.advance_days(w.env, 8)

      assert %{ok: false, error: %{code: :undo_expired}} = undo(w, ids.target)
    end

    test "DE21 an expired claim disputed, archived and dismissed comes back expired" do
      for {type, side} <- [doubtful: :target, contradiction: :target, contradiction: :other] do
        w = Fixture.setup(actors: World.actors())

        [target, other] =
          for text <- ["Gutters are yearly.", "Gutters are monthly."] do
            id = active_claim(w, area: "building-solutions", text: text)
            :ok = w.d.claims.save(tx(w.d), %{claim(w, id) | state: :expired})
            id
          end

        cmd = %{request_id: req(), id: target, type: type, reason: "Unsure."}
        cmd = if type == :contradiction, do: Map.put(cmd, :against, other), else: cmd
        {:ok, %{dispute_id: dispute}} = Dispute.run(w.d, "pedro", cmd)
        id = if side == :target, do: target, else: other

        World.archive!(w, id)
        assert %{ok: true} = World.decide(w, dispute, :approve)
        assert %{ok: true} = undo(w, id)

        assert stood(w, id) == :expired, "#{type} #{side}"
      end
    end

    test "DE21 the claim against an upheld dispute, archived, comes back expired" do
      {w, ids} = world()
      :ok = w.d.disputes.save(tx(w.d), %{dispute_of(w, ids) | against_previous_state: :expired})
      World.archive!(w, ids.other)
      assert %{ok: true} = close(w, ids, :archive)

      assert %{ok: true} = undo(w, ids.other)
      assert stood(w, ids.other) == :expired
    end

    test "DE27 the archive of the claim on the other side stays undoable" do
      {w, ids} = world()
      World.archive!(w, ids.other)
      assert %{ok: true} = close(w, ids, :archive)
      assert %{ok: true} = undo(w, ids.other)
      assert stood(w, ids.other) == :active
    end

    test "DE27 an old upheld dispute or a dismissed one does not stop the undo of a later archive" do
      {w, ids} = world()
      assert %{ok: true} = close(w, ids, :archive)
      World.archive!(w, ids.other)
      assert %{ok: true} = undo(w, ids.other)

      {w, ids} = world()
      World.archive!(w, ids.target)
      assert %{ok: true} = close(w, ids, :approve)
      assert %{ok: true} = undo(w, ids.target)
      World.archive!(w, ids.target)
      assert %{ok: true} = undo(w, ids.target)
    end
  end
end
