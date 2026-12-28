defmodule Tejente.Knowledge.UndoTest do
  # SPRINT-141: decide with the action undo puts back an archive or a rejection.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims, Propose, Undo}
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.History.Application.{ListActivity, ListEvents}
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Sources}
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Application.{Context, ReviewQueue}
  alias Tejente.Knowledge.Shared.Application.Prompts.ExtractClaims
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause
  alias Tejente.Knowledge.Subscriptions.Application.Subscribe
  alias Tejente.Knowledge.Test.DryRunWorld, as: World
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env, HashingEmbedder, OMap, TrayStore, UnitOfWork}

  defmodule DownEmbedder do
    @moduledoc false
    defdelegate model(scope), to: HashingEmbedder
    def embed(_scope, _texts, _input), do: {:error, :down}
  end

  @area "building-solutions"
  @week 7 * 86_400

  defp run(w, actor, cmd) do
    {:ok, res} = Decide.run(w.d, actor, Map.put_new_lazy(cmd, :request_id, &req/0))
    res
  end

  defp item(w, actor, cmd), do: hd(run(w, actor, cmd).results)

  defp decide!(w, actor, cmd) do
    item = item(w, actor, cmd)
    assert item.ok, inspect(item)
    item
  end

  defp archive!(w, id, actor \\ "ana"),
    do: decide!(w, actor, %{ids: [id], action: :archive, reason: "By mistake."})

  defp reject!(w, id, actor \\ "ana"),
    do: decide!(w, actor, %{ids: [id], action: :reject, reason: "Not so."})

  defp undo(w, id, actor \\ "ana", extra \\ %{}),
    do:
      item(
        w,
        actor,
        Map.merge(%{ids: [id], action: :undo, reason: "It was the wrong one."}, extra)
      )

  # the network's records, but the answer kept for the requestId
  defp written(w), do: Map.delete(Env.net(w.d.scope).db, :idempotency)

  defp undo!(w, id, actor \\ "ana") do
    item = undo(w, id, actor)
    assert item.ok, inspect(item)
    item
  end

  defp code(item), do: get_in(item, [:error, :code])

  defp claim_in(w, area, text), do: World.claim_in(w, area, text)

  defp roof(w), do: claim_in(w, @area, "Roofs are built with a double membrane.")

  defp propose(w, actor \\ "pedro", fields),
    do: World.propose(w, actor, Keyword.put_new(fields, :area, @area))

  defp causes(w, id), do: claim(w, id).suspicion_causes

  defp events(w, type), do: Enum.filter(db(w).events, &(&1.type == type))

  defp notices(w), do: db(w).outbox

  defp later(w, seconds),
    do: Clock.set(w.env, DateTime.add(Clock.now(w.d.scope), seconds, :second))

  defp put(w, id, fields),
    do: :ok = w.d.claims.save(tx(w.d), struct!(claim(w, id), fields))

  defp found(w, text) do
    {:ok, res} = Search.run(w.d, "ana", %{question: text})
    for r <- res.results, do: r.id
  end

  # a claim of the area that `id` depends on
  defp under(w, id, text \\ "Membranes are certified yearly.") do
    base = claim_in(w, @area, text)
    depend(w, id, base)
    base
  end

  # with the use case: what happened meanwhile is worked out from the events
  defp depend(w, from, to) do
    {:ok, _} = Link.run(w.d, "ana", %{request_id: req(), from: from, to: to, type: :depends_on})
  end

  describe "undoing an archive" do
    test "DE21 the claim is back with its id, version, text, links and validity, and search finds it" do
      w = setup()
      id = roof(w)
      base = under(w, id)
      before = claim(w, id)

      archive!(w, id)
      refute id in found(w, before.text)
      assert %{effects: [first | _]} = undo!(w, id)

      assert first == "#{id} restored (active)"
      assert claim(w, id) == before
      assert w.d.graph.exists?(w.d.scope, %{from: id, to: base, type: :depends_on})
      assert id in found(w, before.text)
      assert OMap.has?(db(w).vectors, id)
    end

    test "DE21 returns to each state it could have had" do
      for state <- [:active, :suspect, :expired, :disputed] do
        w = setup()
        id = roof(w)

        case state do
          :suspect ->
            cause = SuspicionCause.new("claim_gone", :change, "v2")
            put(w, id, state: :suspect, suspicion_causes: [cause])

          :expired ->
            put(w, id, state: :expired)

          :disputed ->
            World.dispute(w, "pedro", id: id, type: :doubtful)

          :active ->
            :ok
        end

        before = claim(w, id)
        assert before.state == state
        archive!(w, id)
        undo!(w, id)
        assert claim(w, id) == before, "#{state}"
      end
    end

    test "DE21 a dispute open when it was archived leaves it disputed only if it is still open" do
      w = setup()
      id = roof(w)
      dispute = World.dispute(w, "pedro", id: id, type: :doubtful)
      archive!(w, id)

      stored = w.d.disputes.get(w.d.scope, dispute)
      :ok = w.d.disputes.save(tx(w.d), %{stored | open: false})

      undo!(w, id)
      assert claim(w, id).state == :active
    end

    test "DE21 a claim whose validity ended meanwhile returns and the expiry job expires it" do
      w = setup()
      id = roof(w)
      put(w, id, valid_until: DateTime.add(Clock.now(w.d.scope), 3600, :second))
      archive!(w, id)
      later(w, 7200)

      undo!(w, id)
      assert claim(w, id).state == :active
      {:ok, %{expired: [^id]}} = ExpireClaims.run(w.d)
      assert claim(w, id).state == :expired
    end

    test "DE22 its dependents recover when the archive was their only cause, and keep any other" do
      w = setup()
      id = roof(w)
      wall = claim_in(w, @area, "Walls use the double membrane of the roof.")
      site = claim_in(w, "projects", "The Ruzafa site uses the roof wall.")
      link(w, wall, id)
      link(w, site, wall, :uses)
      other = SuspicionCause.new("claim_other", :change, "v2")
      put(w, site, state: :suspect, suspicion_causes: [other])

      archive!(w, id)
      assert claim(w, wall).state == :suspect

      item = undo!(w, id)
      assert %{state: :active, suspicion_causes: []} = claim(w, wall)
      assert %{state: :suspect, suspicion_causes: [^other]} = claim(w, site)
      assert "#{wall} cause removed" in item.effects
      assert "#{site} cause removed" in item.effects
      assert item.by_area == [%{area: @area, claims: 1}, %{area: "projects", claims: 1}]
      assert item.notice =~ "cannot see"
    end

    test "DE22 a claim archived, undone and archived again removes only that archive's cause" do
      w = setup()
      id = roof(w)
      wall = claim_in(w, @area, "Walls use the double membrane of the roof.")
      link(w, wall, id)

      archive!(w, id)
      undo!(w, id)
      archive!(w, id)
      assert [%{root: ^id, origin: :archive}] = causes(w, wall)
      undo!(w, id)
      assert causes(w, wall) == []
    end

    test "DE23 a claim it depends on that changed meanwhile leaves it suspect with that cause" do
      w = setup()
      id = roof(w)
      base = under(w, id)
      archive!(w, id)

      change =
        propose(w, type: :change, about: base, text: "Membranes are certified twice a year.")

      decide!(w, "ana", %{ids: [change], action: :approve})
      assert claim(w, id).state == :archived

      assert %{effects: [first | _]} = undo!(w, id)
      assert first == "#{id} restored (suspect)"
      assert [%{root: ^base, origin: :change, ref: "v2"}] = causes(w, id)
    end

    test "DE23 one that was archived, expired or disputed meanwhile leaves it suspect with that cause" do
      for origin <- [:archive, :expiry, :dispute] do
        w = setup()
        id = roof(w)
        base = under(w, id)
        archive!(w, id)

        case origin do
          :archive ->
            archive!(w, base)

          :expiry ->
            put(w, base, valid_until: Clock.now(w.d.scope))
            later(w, 1)
            {:ok, %{expired: [^base]}} = ExpireClaims.run(w.d)

          :dispute ->
            World.dispute(w, "pedro", id: base, type: :doubtful)
        end

        undo!(w, id)
        assert claim(w, id).state == :suspect, "#{origin}"
        assert [%{root: ^base, origin: ^origin}] = causes(w, id)
      end
    end

    test "DE23 the cause of a claim further down comes too" do
      w = setup()
      id = roof(w)
      middle = under(w, id)
      base = under(w, middle, "The certifier is Aenor.")
      archive!(w, id)
      archive!(w, base)

      undo!(w, id)
      assert [%{root: ^base, origin: :archive}] = causes(w, id)
    end

    test "DE23 one that did not change, or whose change was renewed or undone, leaves it clean" do
      w = setup()
      id = roof(w)
      untouched = under(w, id)
      renewed = under(w, id, "Gutters are cleaned twice a year.")
      restored = under(w, id, "Ramps have a slope of six per cent.")
      over = under(w, id, "Stairs have two handrails.")
      dispute = World.dispute(w, "pedro", id: over, type: :doubtful)
      decide!(w, "ana", %{ids: [dispute], action: :approve})
      archive!(w, id)

      change = propose(w, type: :change, about: renewed, text: "Gutters are cleaned monthly.")
      decide!(w, "ana", %{ids: [change], action: :approve})
      decide!(w, "ana", %{ids: [renewed], action: :renew})
      archive!(w, restored)
      undo!(w, restored)
      assert claim(w, untouched).state == :active

      assert undo!(w, id).effects == ["#{id} restored (active)"]

      assert causes(w, id) == []
    end

    test "DE23 the cause a renewal cleared before the archive does not come back" do
      w = setup()
      id = roof(w)
      base = under(w, id)
      put(w, base, valid_until: Clock.now(w.d.scope))
      later(w, 1)
      {:ok, _} = ExpireClaims.run(w.d)
      decide!(w, "ana", %{ids: [id], action: :renew})
      assert causes(w, id) == []
      archive!(w, id)

      undo!(w, id)
      assert claim(w, id).state == :active
    end

    test "DE24 refuses with the AI of the network stopped, before anything is written" do
      w = setup()
      id = roof(w)
      archive!(w, id)
      before = written(w)

      assert code(undo(%{w | d: %{w.d | embedder: DownEmbedder}}, id)) == :embedding_failed
      assert written(w) == before
    end
  end

  describe "undoing a rejection" do
    defp imported(w, fields) do
      id = propose(w, fields)
      put(w, id, origin: :import)
      id
    end

    defp guide(w), do: w.d.guides.similar(w.d.scope, @area, "x", 10)

    test "DE25 the proposal is back in the queue of its owner and can be approved, with no AI" do
      w = setup()
      id = propose(w, text: "Doors open outwards.")
      before = claim(w, id)
      reject!(w, id)

      item = undo!(%{w | d: %{w.d | embedder: DownEmbedder}}, id)
      assert item.effects == ["#{id} proposed again"]
      refute Map.has_key?(item, :by_area)
      assert claim(w, id) == before

      actor = Context.resolve!(w.d, "ana")
      assert id in Enum.map(ReviewQueue.open_proposals(w.d, actor, [@area]), & &1.id)

      decide!(w, "ana", %{ids: [id], action: :approve})
      assert claim(w, id).state == :active
    end

    test "DE25 removes only the example this rejection left, and it leaves the extraction prompt" do
      w = setup()

      earlier = %{
        kind: :rejected,
        claim_text: "Doors open outwards.",
        excerpt: "x",
        reason: "Old."
      }

      :ok = w.d.guides.add_example(tx(w.d), @area, earlier)
      first = imported(w, text: "Doors open outwards.")
      second = imported(w, text: "Doors open outwards.")
      reject!(w, first)
      reject!(w, second)
      kept = [earlier, Enum.at(guide(w), 2)]

      undo!(w, first)

      assert guide(w) == kept
      assert kept |> List.last() |> Map.get(:claim) == second
      reasons = Enum.map(guide(w), & &1.reason)
      assert reasons == ["Old.", "Not so."]
    end

    test "DE25 its example no longer reaches the extraction prompt, the others do" do
      w = setup()
      wrong = imported(w, text: "Doors open outwards.")
      right = imported(w, text: "Stairs have one handrail.")
      reject!(w, wrong)
      reject!(w, right)

      prompt = fn ->
        ExtractClaims.prompt(%{
          area: @area,
          other_areas: [],
          context: [],
          title: nil,
          text: "Some text.",
          guide: guide(w),
          questions: false
        })
      end

      assert prompt.() =~ "Doors open outwards."
      undo!(w, wrong)
      refute prompt.() =~ "Doors open outwards."
      assert prompt.() =~ "Stairs have one handrail."
      # the id of the claim is for the undo, not for the model
      refute prompt.() =~ right
    end

    test "DE26 each gap it answered returns to it, and a gap that is taken is left as it is" do
      w = setup()
      id = propose(w, text: "Doors open outwards.")

      for gap <- ~w(gap_free gap_taken gap_closed),
          do: World.gap(w, gap, state: :proposed, proposal: id)

      reject!(w, id)
      other = propose(w, text: "Doors open inwards.", resolves_gap: "gap_taken")
      decide!(w, "ana", %{ids: ["gap_closed"], action: :close_gap, close_reason: :not_covered})

      item = undo!(w, id)

      assert %{state: :proposed, proposal: ^id} = OMap.get(db(w).gaps, "gap_free")
      assert %{state: :proposed, proposal: ^other} = OMap.get(db(w).gaps, "gap_taken")
      assert %{state: :closed} = OMap.get(db(w).gaps, "gap_closed")

      assert Enum.sort(item.effects) ==
               Enum.sort([
                 "#{id} proposed again",
                 "gap_free waits for it again",
                 "gap_taken is left as it is: #{id} returns without it",
                 "gap_closed is left as it is: #{id} returns without it"
               ])

      decide!(w, "ana", %{ids: [id], action: :approve})
      assert %{state: :resolved, proposal: ^id} = OMap.get(db(w).gaps, "gap_free")
      assert %{proposal: ^other} = OMap.get(db(w).gaps, "gap_taken")
    end

    test "DE26 a rejected change over an existing claim waits again and can be approved" do
      w = setup()
      target = roof(w)
      id = propose(w, type: :change, about: target, text: "Roofs take a triple membrane.")
      reject!(w, id)

      undo!(w, id)
      assert %{state: :proposed, kind: :change, about: ^target} = claim(w, id)
      decide!(w, "ana", %{ids: [id], action: :approve})
      assert claim(w, target).text == "Roofs take a triple membrane."
    end
  end

  describe "a refusal" do
    defp refused(w, id, code, actor \\ "ana") do
      before = written(w)
      item = undo(w, id, actor)
      assert %{ok: false, effects: []} = item
      assert code(item) == code, inspect(item)
      assert written(w) == before
      item.error.message
    end

    test "DE27 a claim whose last decision is another one has nothing to undo" do
      w = setup()
      active = roof(w)
      queued = propose(w, text: "Doors open outwards.")
      refused(w, active, :nothing_to_undo)
      refused(w, queued, :nothing_to_undo)

      archive!(w, active)
      undo!(w, active)
      refused(w, active, :nothing_to_undo)
    end

    test "DE27 refuses a merged claim, an absorbed change and an upheld dispute, saying why" do
      w = setup()
      kept = roof(w)
      merged = claim_in(w, @area, "Every roof takes a double membrane.")
      decide!(w, "ana", %{ids: [merged], action: :merge, merge_into: kept})
      assert refused(w, merged, :undo_not_possible) =~ "merged"

      change = propose(w, type: :change, about: kept, text: "Roofs take a triple membrane.")
      decide!(w, "ana", %{ids: [change], action: :approve})
      assert refused(w, change, :undo_not_possible) =~ "new version"

      doubted = claim_in(w, @area, "Gutters are cleaned twice a year.")
      dispute = World.dispute(w, "pedro", id: doubted, type: :doubtful)
      decide!(w, "ana", %{ids: [dispute], action: :archive, reason: "Right."})
      assert refused(w, doubted, :undo_not_possible) =~ "dispute"
    end

    test "DE27 refuses what was decided before the previous state was recorded" do
      w = setup()
      archived = roof(w)
      rejected = propose(w, text: "Doors open outwards.")
      archive!(w, archived)
      reject!(w, rejected)

      old = fn events ->
        Enum.map(events, &%{&1 | data: Map.delete(&1.data, :previous)})
      end

      Env.update_db(w.d.scope, &%{&1 | events: old.(&1.events)})

      assert refused(w, archived, :undo_not_possible) =~ "previous state"
      assert refused(w, rejected, :undo_not_possible) =~ "previous state"
    end

    test "DE27 takes seven days counted from the decision, and not a second more" do
      w = setup()
      id = roof(w)
      other = claim_in(w, @area, "Gutters are cleaned twice a year.")
      proposal = propose(w, text: "Doors open outwards.")
      archive!(w, id)
      archive!(w, other)
      reject!(w, proposal)

      later(w, @week)
      undo!(w, id)

      later(w, 1)
      assert refused(w, other, :undo_expired) =~ "7 days"
      assert refused(w, proposal, :undo_expired) =~ "7 days"
    end

    test "DE27 needs a reason" do
      w = setup()
      id = roof(w)
      archive!(w, id)

      for reason <- [nil, "  "] do
        assert code(item(w, "ana", %{ids: [id], action: :undo, reason: reason})) ==
                 :reason_required
      end
    end

    test "DE27 an area being retired takes nothing back" do
      w = setup()
      id = roof(w)
      archive!(w, id)
      area = w.d.areas.get(w.d.scope, @area)
      Env.update_net(w.d.scope, &put_in(&1.areas[@area], %{area | status: :retiring}))
      refused(w, id, :area_retiring)
    end

    test "DE27 does not apply to a dispute or a gap, and a missing one is not told apart" do
      w = setup()
      id = roof(w)
      dispute = World.dispute(w, "pedro", id: id, type: :doubtful)
      World.gap(w, "gap_open", [])

      refused(w, dispute, :invalid_action)
      refused(w, "gap_open", :invalid_action)
      refused(w, "gap_none", :not_found)
      refused(w, "dispute_none", :not_found)
      refused(w, "claim_none", :not_found)
    end
  end

  describe "who undoes" do
    test "DE28 whoever may archive undoes the archive of another" do
      w = setup()
      id = claim_in(w, @area, "Gutters are cleaned twice a year.")
      archive!(w, id, "ana")
      # the minutes agent holds the role of the owner of the area but decides only by delegation
      assert code(undo(w, id, "agent:minutes")) == :forbidden

      delegate(w, "agent:minutes", ["archive"])
      undo!(w, id, "agent:minutes")
    end

    test "DE28 who may not, or lost the permission, gets the error of deciding" do
      w = setup()
      id = roof(w)
      delegate(w, "agent:prices", ["archive"])
      archive!(w, id, "agent:prices")

      assert code(undo(w, id, "pedro")) == :forbidden
      delegate(w, "agent:prices", ["renew"])
      assert code(undo(w, id, "agent:prices")) == :forbidden
    end

    test "DE28 undoing a rejection takes the permission to reject" do
      w = setup()
      id = propose(w, text: "Doors open outwards.")
      reject!(w, id)
      delegate(w, "agent:prices", ["archive"])
      assert code(undo(w, id, "agent:prices")) == :forbidden
      delegate(w, "agent:prices", ["reject"])
      undo!(w, id, "agent:prices")
    end

    test "DE28 who does not see the claim gets not_found, as for one that is not there" do
      w = setup()
      id = roof(w)
      put(w, id, visibility: "role:site-manager")
      archive!(w, id)

      hidden = undo(w, id, "pedro")
      missing = undo(w, "claim_999999", "pedro")
      assert code(hidden) == :not_found

      assert String.replace(hidden.error.message, id, "claim_999999") == missing.error.message
    end

    test "DE29 one refused does not stop the others" do
      w = setup()
      first = roof(w)
      active = claim_in(w, @area, "Gutters are cleaned twice a year.")
      second = propose(w, text: "Doors open outwards.")
      archive!(w, first)
      reject!(w, second)

      res = run(w, "ana", %{ids: [first, active, second], action: :undo, reason: "Wrong."})

      assert [%{id: ^first, ok: true}, %{id: ^active, ok: false}, %{id: ^second, ok: true}] =
               res.results

      assert claim(w, first).state == :active
      assert claim(w, second).state == :proposed
    end

    test "DE29 two undos at once write one" do
      w = setup()
      id = roof(w)
      wall = claim_in(w, @area, "Walls use the double membrane of the roof.")
      link(w, wall, id)
      archive!(w, id)

      results =
        1..2
        |> Enum.map(fn _ -> Task.async(fn -> undo(w, id) end) end)
        |> Task.await_many()

      assert [false, true] == results |> Enum.map(& &1.ok) |> Enum.sort()
      assert [:nothing_to_undo] == for(r <- results, not r.ok, do: code(r))
      assert length(events(w, "ClaimArchiveUndone")) == 1
      assert length(events(w, "SuspicionCleared")) == 1
    end
  end

  describe "a race" do
    # `during` runs once, when the locks are asked for: after everything read before them
    defp undo_after(w, id, during) do
      UnitOfWork.before_next_lock(w.env, during)
      undo(w, id)
    end

    test "DE29 another undo between the check and the lock is seen: only one writes" do
      w = setup()
      id = roof(w)
      archive!(w, id)

      item = undo_after(w, id, fn -> undo!(w, id) end)

      assert code(item) == :nothing_to_undo
      assert length(events(w, "ClaimArchiveUndone")) == 1
    end

    test "DE29 another archive between the check and the lock is the one undone" do
      w = setup()
      id = roof(w)
      archive!(w, id)

      item =
        undo_after(w, id, fn ->
          undo!(w, id)
          archive!(w, id)
        end)

      assert item.ok
      [_, second] = events(w, "ClaimArchived")
      assert List.last(events(w, "ClaimArchiveUndone")).data.undoes == second.id
    end

    test "DE29 another archive between the look and the lock is walked from its own past" do
      w = setup()
      id = roof(w)
      base = claim_in(w, @area, "Membranes are certified yearly.")
      archive!(w, id)

      item =
        undo_after(w, id, fn ->
          undo!(w, id)
          depend(w, id, base)
          archive!(w, id)
          change = propose(w, type: :change, about: base, text: "Certified twice a year.")
          decide!(w, "ana", %{ids: [change], action: :approve})
        end)

      assert item.ok
      assert [%{root: ^base, origin: :change}] = causes(w, id)
    end

    test "DE31 another archive between the look and the lock: who was told of that one hears" do
      w = setup()
      id = roof(w)
      wall = claim_in(w, "projects", "The Ruzafa wall uses the roof membrane.")
      depend(w, wall, id)
      archive!(w, id)

      item =
        undo_after(w, id, fn ->
          undo!(w, id)

          {:ok, _} =
            Subscribe.run(w.d, "pedro", %{
              request_id: req(),
              target: %{claim: id},
              events: [:change]
            })

          archive!(w, id)
        end)

      assert item.ok
      [_, undone] = events(w, "ClaimArchiveUndone")
      told = for n <- notices(w), n.event.id == undone.id, do: n.recipient
      assert "pedro" in told
      assert claim(w, wall).owner in told
      assert told == Enum.uniq(told)
    end

    test "DE23 a change and a merge of what it depends on, made before the locks, are seen" do
      w = setup()
      id = roof(w)
      base = under(w, id)
      survivor = claim_in(w, @area, "Membranes are certified every year.")
      archive!(w, id)

      item =
        undo_after(w, id, fn ->
          change = propose(w, type: :change, about: base, text: "Certified twice a year.")
          decide!(w, "ana", %{ids: [change], action: :approve})
          decide!(w, "ana", %{ids: [base], action: :merge, merge_into: survivor})
        end)

      assert item.ok
      assert [%{root: ^base, origin: :change}] = causes(w, id)
      assert w.d.graph.exists?(w.d.scope, %{from: id, to: survivor, type: :depends_on})
    end

    test "DE26 an undo and a new proposal for the same gap leave one proposal on it" do
      for _ <- 1..20 do
        w = setup()
        id = propose(w, text: "Doors open outwards.")
        World.gap(w, "gap_one", state: :proposed, proposal: id)
        reject!(w, id)

        command = cmd(area: @area, text: "Doors open inwards.", resolves_gap: "gap_one")

        [undone, {:ok, proposed}] =
          [
            fn -> undo(w, id) end,
            fn -> Propose.run(w.d, "pedro", command) end
          ]
          |> Enum.map(&Task.async/1)
          |> Task.await_many()

        assert undone.ok
        gap = OMap.get(db(w).gaps, "gap_one")

        case proposed.status do
          :queued ->
            assert gap.proposal == proposed.claim_id
            assert "gap_one is left as it is: #{id} returns without it" in undone.effects

          :rejected ->
            assert gap.proposal == id
            assert "gap_one waits for it again" in undone.effects
        end
      end
    end
  end

  describe "the record" do
    test "DE30 the events keep the previous state, the reason and the event they undo" do
      w = setup()
      id = roof(w)
      proposal = propose(w, text: "Doors open outwards.")
      World.gap(w, "gap_refused", state: :proposed, proposal: proposal)
      archive!(w, id)
      reject!(w, proposal)
      undo!(w, id)
      undo!(w, proposal)

      [archived] = events(w, "ClaimArchived")
      [rejected] = events(w, "ClaimRejected")
      assert archived.data.previous == :active

      for {type, data} <- [
            {"claim_archived", archived.data},
            {"claim_rejected", rejected.data},
            {"claim_archive_undone", hd(events(w, "ClaimArchiveUndone")).data},
            {"claim_rejection_undone", hd(events(w, "ClaimRejectionUndone")).data}
          ] do
        frozen =
          Path.join(__DIR__, "../../fixtures/events/knowledge.#{type}.json")
          |> File.read!()
          |> JSON.decode!()

        keys = data |> Map.drop([:via, :via_id, :human]) |> Map.keys()
        assert Enum.sort(Enum.map(keys, &Atom.to_string/1)) == frozen["data"], type
      end

      assert hd(events(w, "ClaimArchiveUndone")).data.undoes == archived.id
      assert hd(events(w, "ClaimRejectionUndone")).data.undoes == rejected.id
      assert hd(events(w, "ClaimArchiveUndone")).data.reason == "It was the wrong one."
    end

    test "DE30 history keeps the decision and shows the undo" do
      w = setup()
      id = roof(w)
      archive!(w, id)
      undo!(w, id)

      {:ok, %{entries: entries}} =
        Tejente.Knowledge.History.Application.History.run(w.d, "ana", %{id: id})

      assert ["archived: By mistake.", "archive undone: It was the wrong one."] =
               entries |> Enum.map(& &1.summary) |> Enum.take(-2)

      assert List.last(entries).actor == "ana"
    end
  end

  describe "where an undo shows" do
    test "PN13 a tray takes a proposal again once its rejection is undone, and drops it when rejected" do
      w = setup()
      w = %{w | d: %{w.d | trays: TrayStore}}
      id = propose(w, text: "Doors open outwards.")

      opts = %{
        key: "claude",
        key_id: "k-claude",
        permissions: Enum.map(Sources.all(), & &1.permission())
      }

      {:ok, _} = Pending.run(w.d, "ana", %{}, opts)

      stored = fn ->
        {:ok, %{failed: []}} = ApplyChanges.run(w.d)
        for i <- TrayStore.items(w.d.scope, "k-claude"), do: {i.type, i.id}
      end

      assert stored.() == [decision: id]
      reject!(w, id)
      assert stored.() == []
      undo!(w, id)
      assert stored.() == [decision: id]
    end

    test "PN13 every source that follows a decision follows its undo" do
      for source <- Sources.all() do
        types = source.events()

        if "ClaimArchived" in types,
          do: assert("ClaimArchiveUndone" in types, inspect(source))

        if "ClaimRejected" in types,
          do: assert("ClaimRejectionUndone" in types, inspect(source))
      end
    end

    test "AC2 activity shows both undos, and the proposal waits again" do
      w = setup()
      id = roof(w)
      proposal = propose(w, text: "Doors open outwards.")
      archive!(w, id)
      reject!(w, proposal)
      later(w, 60)
      undo!(w, id)
      undo!(w, proposal)

      {:ok, %{items: items}} = ListActivity.run(w.d, "ana", %{scope: :network})
      of = fn verb -> Enum.find(items, &(&1.verb == verb)) end

      assert %{kind: :decide, result: :ok, link: {:claim, ^id}, info: %{reason: reason}} =
               of.(:archive_undone)

      assert reason == "It was the wrong one."
      assert %{kind: :decide, link: {:claim, ^proposal}} = of.(:rejection_undone)

      assert Enum.find(items, &(&1.verb == :proposed and &1.link == {:claim, proposal})).result ==
               :pending
    end

    test "MC7 who follows changes reads that an archive was undone, never that a rejection was" do
      w = setup()
      id = roof(w)
      proposal = propose(w, text: "Doors open outwards.")
      archive!(w, id)
      reject!(w, proposal)
      target = %{kind: :change, target: %{area: @area}}
      {:ok, %{cursor: cursor}} = ListEvents.run(w.d, "pedro", target)
      undo!(w, id)
      undo!(w, proposal)

      {:ok, %{events: events}} = ListEvents.run(w.d, "pedro", Map.put(target, :cursor, cursor))
      assert [%{type: "ClaimArchiveUndone", claim: ^id}] = events
    end
  end

  describe "rectifications" do
    defp follow(w, actor, target) do
      {:ok, _} =
        Subscribe.run(w.d, actor, %{request_id: req(), target: target, events: [:change]})
    end

    defp about_undo(w, type) do
      [event] = events(w, type)
      for n <- notices(w), n.event.id == event.id, do: n.recipient
    end

    test "DE31 who no longer sees the claim gets no rectification, nor who was never told" do
      w = setup()
      id = roof(w)
      site = claim_in(w, "projects", "The Ruzafa site uses the roof membrane.")
      link(w, site, id)
      follow(w, "pedro", %{claim: id})
      follow(w, "rosa", %{claim: id})

      archive!(w, id)
      follow(w, "eva", %{claim: id})
      put(w, id, visibility: "role:quality-lead")

      undo!(w, id)

      # pedro and the owner of what depends on it no longer see it; eva was never told
      assert about_undo(w, "ClaimArchiveUndone") == ["rosa"]
    end

    test "DE31 one notice to each who was told, also when told twice" do
      w = setup()
      id = roof(w)
      site = claim_in(w, "projects", "The Ruzafa site uses the roof membrane.")
      link(w, site, id)
      follow(w, "pedro", %{claim: id})
      follow(w, "pedro", %{area: @area})
      follow(w, "marta", %{claim: site})

      archive!(w, id)
      follow(w, "eva", %{claim: id})
      undo!(w, id)

      assert Enum.sort(about_undo(w, "ClaimArchiveUndone")) == ["pedro", "role:partner"]

      assert Enum.all?(
               notices(w),
               &(&1.event.type != "ClaimArchiveUndone" or &1.summary =~ "It was the wrong one.")
             )
    end

    test "DE31 the author of a proposal is told that it waits again" do
      w = setup()
      id = propose(w, text: "Doors open outwards.")
      reject!(w, id)
      undo!(w, id)
      assert about_undo(w, "ClaimRejectionUndone") == ["pedro"]
    end
  end

  describe "a simulation of an undo" do
    test "DE32 says what undoing would do and writes nothing" do
      w = setup()
      id = roof(w)
      base = under(w, id)
      wall = claim_in(w, @area, "Walls use the double membrane of the roof.")
      link(w, wall, id)
      proposal = imported(w, text: "Doors open outwards.")
      World.gap(w, "gap_refused", state: :proposed, proposal: proposal)
      archive!(w, id)
      archive!(w, base)
      reject!(w, proposal)
      follow(w, "pedro", %{area: @area})

      snapshot = fn -> w.d.scope |> Env.net() |> Map.drop([:ai_usage, :usage]) end

      for target <- [id, proposal] do
        before = snapshot.()
        cmd = %{ids: [target], action: :undo, dry_run: true}
        simulated = item(w, "ana", cmd)
        assert %{ok: true, needs_reason: true} = simulated
        assert snapshot.() == before

        decided = undo!(w, target)
        assert Map.delete(simulated, :needs_reason) == decided
      end
    end
  end

  describe "a change that waits again" do
    test "DE26 says when its claim has a newer version, also simulating" do
      w = setup()
      id = roof(w)
      first = propose(w, type: :change, about: id, text: "Roofs have a triple membrane.")
      reject!(w, first)
      assert undo!(w, first).effects == ["#{first} proposed again"]
      reject!(w, first)

      second = propose(w, type: :change, about: id, text: "Roofs have a single membrane.")
      decide!(w, "ana", %{ids: [second], action: :approve})

      said =
        "#{first} changes #{id}, which has a newer version (v2) than the one it was written on"

      assert undo(w, first, "ana", %{dry_run: true}).effects == ["#{first} proposed again", said]
      assert undo!(w, first).effects == ["#{first} proposed again", said]
      assert claim(w, first).state == :proposed
    end

    test "DE26 says when its claim no longer stands, only to who sees it" do
      w = setup()
      id = roof(w)
      change = propose(w, type: :change, about: id, text: "Roofs have a triple membrane.")
      reject!(w, change)
      archive!(w, id)

      said = "#{change} changes #{id}, which is archived now"
      assert said in undo(w, change, "ana", %{dry_run: true}).effects

      put(w, id, area: "projects", visibility: "role:partner")
      hide_area(w, "projects", "role:partner")
      assert undo!(w, change).effects == ["#{change} proposed again"]
    end
  end

  describe "what the decider does not see" do
    test "DE33 a hidden cause makes it suspect and a hidden gap returns, and neither is named" do
      w = setup()
      id = roof(w)
      secret = claim_in(w, "projects", "The partner's secret price list.")
      depend(w, id, secret)
      proposal = propose(w, text: "Doors open outwards.")
      World.gap(w, "gap_secret", state: :proposed, proposal: proposal, area: "projects")
      archive!(w, id)
      reject!(w, proposal)
      archive!(w, secret, "marta")
      put(w, secret, visibility: "role:partner")
      hide_area(w, "projects", "role:partner")

      first = undo!(w, id)
      second = undo!(w, proposal)

      assert [%{root: ^secret, origin: :archive}] = causes(w, id)
      assert %{state: :proposed, proposal: ^proposal} = OMap.get(db(w).gaps, "gap_secret")

      told =
        for n <- notices(w),
            n.recipient == "role:site-manager",
            n.event.type in ~w(ClaimMarkedSuspect ClaimArchiveUndone ClaimRejectionUndone),
            do: n.summary

      for text <- [inspect(first), inspect(second) | told] do
        refute text =~ secret
        refute text =~ "gap_secret"
      end
    end
  end

  describe "available" do
    test "WB24 tells who may undo, who decided and until when, and nothing otherwise" do
      w = setup()
      id = roof(w)
      assert {:ok, nil} = Undo.available(w.d, "ana", %{id: id})
      at = Clock.now(w.d.scope)
      archive!(w, id)

      assert {:ok, %{kind: :archive, by: "ana", at: ^at, until: until}} =
               Undo.available(w.d, "ana", %{id: id})

      assert DateTime.diff(until, at) == @week
      assert {:ok, nil} = Undo.available(w.d, "pedro", %{id: id})
      assert {:ok, nil} = Undo.available(w.d, "ana", %{id: "claim_999999"})
      later(w, @week + 1)
      assert {:ok, nil} = Undo.available(w.d, "ana", %{id: id})
    end
  end

  defp delegate(w, to, actions) do
    area = w.d.areas.get(w.d.scope, @area)
    policy = %{area.policy | delegations: [%{to: to, actions: actions}]}
    Env.update_net(w.d.scope, &put_in(&1.areas[@area], %{area | policy: policy}))
  end

  defp hide_area(w, id, visibility) do
    area = w.d.areas.get(w.d.scope, id)
    policy = %{area.policy | default_visibility: visibility}
    Env.update_net(w.d.scope, &put_in(&1.areas[id], %{area | policy: policy}))
  end
end
