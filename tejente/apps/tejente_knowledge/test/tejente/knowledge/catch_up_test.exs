defmodule Tejente.Knowledge.CatchUpTest do
  @moduledoc "CH1-CH18 (SPRINT-146, ADR-138): what changed since the last time."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims, MoveClaim, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Delete}
  alias Tejente.Knowledge.Entities.Application.Link, as: Hang
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.History.Application.CatchUp
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env}

  @start ~U[2026-12-10 10:00:00.000Z]
  @area "building-solutions"

  defmodule NoModel do
    @moduledoc false
    def complete(_scope, _request), do: raise("catch_up called the model")
    def model(_scope), do: raise("catch_up asked for the embedding model")
    def embed(_scope, _texts, _input), do: raise("catch_up embedded")
  end

  # `vault` is an area that only partners see: `pedro`, an employee, does not
  @types ~w(ClaimPublished VersionApproved ClaimMoved ClaimArchived ClaimsMerged DisputeOpened
            ClaimMarkedSuspect DisputeResolved ClaimArchiveUndone SuspicionCleared ClaimExpired
            ClaimRenewed)

  defp client(w) do
    type = %{request_id: req(), area: "projects", name: "client", kind: :generic}
    {:ok, _} = DeclareType.run(w.d, "marta", type)
    cmd = %{request_id: req(), area: "projects", type: "client", name: "Acme Corp"}
    {:ok, %{entity_id: id}} = Create.run(w.d, "marta", cmd)
    id
  end

  defp purge(w, entity) do
    cmd = %{request_id: req(), id: entity, reason: "Asked to be forgotten."}
    {:ok, _} = Delete.run(w.d, "luis", cmd, %{admin: true})
  end

  defp world do
    vault = %Area{
      id: "vault",
      owner: "role:partner",
      policy: policy(level: :open, default_visibility: "role:partner")
    }

    Fixture.setup(areas: Fixture.areas() ++ [vault], now: @start)
  end

  defp key(w, id), do: put_in(w.d.scope.caller, %{actor: "ana", api_key_id: id})

  defp later(w, days \\ 1), do: Clock.advance_days(w.env, days)
  defp now(w), do: Clock.now(w.d.scope)

  defp claim_in(w, text, area \\ @area, extra \\ []) do
    author = if area in ["projects", "vault"], do: "marta", else: "pedro"
    {:ok, r} = Propose.run(w.d, author, cmd([area: area, text: text] ++ extra))

    case r do
      %{status: :published, claim_id: id} ->
        id

      %{status: :queued, claim_id: id} ->
        decide(w, owner(area), :approve, id)
        id
    end
  end

  defp owner("vault"), do: "marta"
  defp owner(area), do: owner_of(area)

  defp decide(w, actor, action, id, extra \\ %{}) do
    cmd = Map.merge(%{request_id: req(), ids: [id], action: action}, extra)
    {:ok, %{results: [%{ok: true} = result]}} = Decide.run(w.d, actor, cmd)
    result
  end

  defp archive(w, id, actor \\ "ana", reason \\ "No longer true."),
    do: decide(w, actor, :archive, id, %{reason: reason})

  defp change(w, id, text, author \\ "pedro", approver \\ "ana") do
    area = w.d.claims.get(w.d.scope, id).area

    {:ok, %{status: status, claim_id: candidate}} =
      Propose.run(w.d, author, cmd(area: area, type: :change, about: id, text: text))

    if status == :queued, do: decide(w, approver, :approve, candidate)
  end

  defp dispute(w, id, actor \\ "rosa", reason \\ "The supplier says otherwise.") do
    {:ok, _} =
      Dispute.run(w.d, actor, %{request_id: req(), id: id, type: :doubtful, reason: reason})
  end

  defp move(w, id, area, actor \\ "marta", reason \\ "It belongs there.") do
    cmd = %{request_id: req(), id: id, area: area, reason: reason}
    {:ok, r} = MoveClaim.run(w.d, actor, cmd)

    if r.status == :queued,
      do: decide(w, owner(area), :approve, r.proposal_id, %{reason: reason})

    r
  end

  defp depend(w, from, to) do
    {:ok, _} = Link.run(w.d, "ana", %{request_id: req(), from: from, to: to, type: :depends_on})
  end

  defp catch_up(w, actor \\ "pedro", cmd \\ %{}) do
    {:ok, result} = CatchUp.run(w.d, actor, cmd)
    result
  end

  defp refused(w, actor, cmd) do
    {:error, error} = CatchUp.run(w.d, actor, cmd)
    error
  end

  defp since(w, at, actor \\ "pedro"), do: catch_up(w, actor, %{since: at})

  defp detail(w, at, area \\ @area, actor \\ "pedro"),
    do: catch_up(w, actor, %{since: at, area: area}).changes

  defp kinds(changes), do: Map.new(changes, &{&1.id, [&1.change | &1[:also] || []]})
  defp one(changes, id), do: Enum.find(changes, &(&1.id == id))
  defp ids(result), do: Enum.map(result[:top] || result[:changes] || [], & &1.id)

  describe "what is told" do
    test "CH3 each kind of change comes, what can no longer be taken as good first" do
      w = world()
      ids = for n <- 1..6, do: claim_in(w, "Rule number #{n} about roof slabs.")
      [changed, archived, disputed, base, moved, expiring] = ids
      dependent = claim_in(w, "Quotes assume the fourth rule about roofs.")
      depend(w, dependent, base)

      {:ok, _} =
        Propose.run(w.d, "pedro", cmd(area: @area, text: "A proposal that waits for review."))

      later(w)
      decide(w, "ana", :renew, expiring, %{valid_until: DateTime.add(now(w), 86_400)})
      later(w, 2)
      from = now(w)
      later(w)

      change(w, changed, "Rule number 1 about roof slabs, revised.")
      later(w)
      archive(w, archived)
      dispute(w, disputed)
      archive(w, base)
      move(w, moved, "projects")
      {:ok, %{expired: [^expiring]}} = ExpireClaims.run(w.d)
      new = claim_in(w, "Stairs have two handrails.")

      result = since(w, from)
      top = result.top

      assert kinds(top) == %{
               changed => [:changed],
               archived => [:archived],
               base => [:archived],
               disputed => [:disputed],
               dependent => [:in_doubt],
               expiring => [:expired],
               moved => [:moved],
               new => [:new]
             }

      assert Enum.map(top, & &1.change) ==
               [:archived, :archived, :disputed, :in_doubt, :expired, :changed, :moved, :new]

      assert %{moved_from: @area, area: "projects", reason: "It belongs there."} = one(top, moved)
      assert %{reason: "No longer true."} = one(top, archived)
      assert %{reason: "[doubtful] " <> _} = one(top, disputed) |> prefixed()
      assert %{causes: [%{claim: ^base, origin: :archive}]} = one(top, dependent)
      assert result.total == 8 and result.more == 0

      assert [%{area: @area, total: 7, changes: counts}, %{area: "projects", total: 1}] =
               result.areas

      assert counts["archived"] == 2 and counts["in_doubt"] == 1 and counts["new"] == 1
    end

    # a dispute keeps its reason without the prefix when it is the first one
    defp prefixed(%{reason: "[" <> _} = item), do: item
    defp prefixed(item), do: Map.update!(item, :reason, &("[doubtful] " <> &1))

    test "CH6 a changed claim gives the text before and now; changed twice, the first and the last" do
      w = world()
      id = claim_in(w, "The discount is 10 %.")
      later(w)
      from = now(w)
      later(w)
      change(w, id, "The discount is 12 %.")
      later(w)
      change(w, id, "The discount is 15 %.")

      assert [
               %{
                 id: ^id,
                 change: :changed,
                 type: :fact,
                 area: @area,
                 text: "The discount is 15 %.",
                 text_before: "The discount is 10 %.",
                 at: at
               }
             ] = since(w, from).top

      assert at == now(w)
    end

    test "CH2 what was put in doubt and cleared, or created and archived, does not come" do
      w = world()
      base = claim_in(w, "The base rule about roof slabs.")
      dependent = claim_in(w, "A quote that assumes the base rule.")
      depend(w, dependent, base)
      later(w)
      from = now(w)
      later(w)

      archive(w, base)
      decide(w, "ana", :undo, base, %{reason: "By mistake."})
      brief = claim_in(w, "A rule that lived for a minute.")
      archive(w, brief)
      rejected = Propose.run(w.d, "pedro", cmd(area: @area, text: "Never mind this one."))
      {:ok, %{claim_id: proposal}} = rejected
      decide(w, "ana", :reject, proposal, %{reason: "No."})

      assert %{no_changes: true, message: "No changes since " <> _} = result = since(w, from)
      refute Map.has_key?(result, :top)
    end

    test "CH2 approved and then changed within the period is new, with what it says now" do
      w = world()
      later(w)
      from = now(w)
      later(w)
      id = claim_in(w, "Handrails are 90 cm high.")
      change(w, id, "Handrails are 100 cm high.")

      assert [%{id: ^id, change: :new, text: "Handrails are 100 cm high."} = item] =
               since(w, from).top

      refute Map.has_key?(item, :text_before)
      refute Map.has_key?(item, :also)
    end

    test "CH2 a merge is told as archived, with what it was merged into" do
      w = world()
      survivor = claim_in(w, "Roofs take a double membrane.")
      merged = claim_in(w, "A roof takes two membranes.")
      later(w)
      from = now(w)
      later(w)
      decide(w, "ana", :merge, merged, %{merge_into: survivor})

      assert [%{id: ^merged, change: :archived, merged_into: ^survivor}] = since(w, from).top
    end

    test "CH2 a claim with no save before the date is not new for that" do
      w = world()
      id = claim_in(w, "An old rule kept from before the snapshots.")
      later(w, 40)
      from = now(w)
      later(w)

      # what an import leaves: the claim, and no save older than the period
      Env.update_db(w.d.scope, fn db -> %{db | claim_states: []} end)
      decide(w, "ana", :renew, id)

      assert %{no_changes: true} = since(w, from)

      archive(w, id)
      assert [%{id: ^id, change: :archived} = item] = since(w, from).top
      refute Map.has_key?(item, :text_before)
    end
  end

  describe "a change taken back after the agent was told it" do
    # `before` happens long ago, `seen` just before the agent asks, `back` a day later: the second call,
    # with the nextSince of the first, has to tell the claim
    defp taken_back(seen, back, before \\ fn _w, id -> id end) do
      w = world()
      id = claim_in(w, "The discount is 10 %.")
      id = before.(w, id)
      later(w)
      from = now(w)
      later(w)
      seen.(w, id)
      Clock.set(w.env, DateTime.add(now(w), 60))
      first = since(w, from, "ana")
      assert id in ids(first)
      later(w)
      back.(w, id)
      {w, id, since(w, first.next_since, "ana")}
    end

    test "CH18 an archive undone" do
      {_w, id, second} =
        taken_back(&archive/2, &decide(&1, "ana", :undo, &2, %{reason: "By mistake."}))

      assert [%{id: ^id, change: :valid_again, reason: "By mistake."}] = second.top
    end

    test "CH18 a text changed and changed back" do
      {_w, id, second} =
        taken_back(
          &change(&1, &2, "The discount is 15 %."),
          &change(&1, &2, "The discount is 10 %.")
        )

      assert [%{id: ^id, change: :changed} = item] = second.top
      assert item.text == "The discount is 10 %."
      assert item.text_before == "The discount is 15 %."
    end

    test "CH18 a dispute opened and dismissed" do
      settle = fn w, id ->
        [dispute] = w.d.disputes.find_open_involving(w.d.scope, id)
        decide(w, "ana", :approve, dispute.id, %{reason: "It holds."})
      end

      {_w, id, second} = taken_back(&dispute/2, settle)
      assert [%{id: ^id, change: :valid_again, reason: "It holds."}] = second.top
    end

    test "CH18 a suspicion cleared" do
      with_base = fn w, id ->
        base = claim_in(w, "The base of the discount.")
        depend(w, id, base)
        Process.put(:base, base)
        id
      end

      {_w, id, second} =
        taken_back(
          fn w, _id -> archive(w, Process.get(:base)) end,
          fn w, _id -> decide(w, "ana", :undo, Process.get(:base), %{reason: "By mistake."}) end,
          with_base
        )

      assert %{change: :valid_again} = one(second.top, id)
    end

    test "CH18 a move and back" do
      {_w, id, second} = taken_back(&move(&1, &2, "projects"), &move(&1, &2, @area))
      assert [%{id: ^id, change: :moved, moved_from: "projects", area: @area}] = second.top
    end

    test "CH18 an expiry and its renewal" do
      lapse = fn w, id ->
        decide(w, "ana", :renew, id, %{valid_until: DateTime.add(now(w), 60)})
        Clock.set(w.env, DateTime.add(now(w), 120))
        {:ok, %{expired: [^id]}} = ExpireClaims.run(w.d)
      end

      {_w, id, second} = taken_back(lapse, &decide(&1, "ana", :renew, &2))
      assert [%{id: ^id, change: :valid_again}] = second.top
    end

    test "CH18 published just before the first call and archived later comes as archived" do
      w = world()
      from = now(w)
      later(w)
      id = claim_in(w, "A rule published a minute before.")
      Clock.set(w.env, DateTime.add(now(w), 60))
      first = since(w, from)
      later(w)
      archive(w, id)

      assert [%{id: ^id, change: :archived}] = since(w, first.next_since).top
    end

    test "CH18 an older claim with no save before the date, archived and undone" do
      w = world()
      id = claim_in(w, "An old rule kept from before the snapshots.")
      later(w, 40)
      Env.update_db(w.d.scope, fn db -> %{db | claim_states: []} end)
      from = now(w)
      later(w)
      archive(w, id)
      Clock.set(w.env, DateTime.add(now(w), 60))
      first = since(w, from)
      later(w)
      decide(w, "ana", :undo, id, %{reason: "By mistake."})

      assert [%{id: ^id, change: :valid_again}] = since(w, first.next_since).top
      # both within one period, away from its start: nothing changed
      assert %{no_changes: true} = since(w, from)
    end

    test "CH18 what was only in a hidden area is not what it is compared with" do
      w = world()
      id = claim_in(w, "The margin is 20 %.", "projects", visibility: "internal")
      later(w)
      from = now(w)
      Clock.set(w.env, DateTime.add(from, 10))
      move(w, id, "vault")
      change(w, id, "The margin is 25 %.", "marta", "marta")
      change(w, id, "The margin is 20 %.", "marta", "marta")
      move(w, id, "projects")
      later(w)

      assert %{no_changes: true} = since(w, from)
    end
  end

  describe "a claim that was out of sight when the reader asked" do
    test "CH18 what changed before it left is told when it comes back" do
      w = world()
      id = claim_in(w, "The margin is 20 %.", "projects", visibility: "internal")
      later(w)
      from = now(w)
      Clock.set(w.env, DateTime.add(from, 600))
      change(w, id, "The margin is 25 %.", "marta", "marta")
      Clock.set(w.env, DateTime.add(now(w), 4000))
      move(w, id, "vault")
      asked = since(w, from, "pedro")
      assert asked.no_changes
      Clock.set(w.env, DateTime.add(now(w), 10))
      move(w, id, "projects")

      assert [%{id: ^id, change: :new, text: "The margin is 25 %."}] =
               since(w, asked.next_since, "pedro").top
    end
  end

  describe "what the calling key changed and somebody else took back" do
    # `k1` asks, writes ten minutes later, a person takes it back an hour after, and `k1` asks again
    defp own_taken_back(write, take_back, extra \\ []) do
      w = world()
      id = claim_in(w, "The discount is 10 %.", extra[:area] || @area, extra[:claim] || [])
      later(w)
      mine = key(w, "k1")
      first = since(mine, now(w), "ana")
      wait(w, 600)
      write.(mine, id)
      wait(w, 3600)
      take_back.(w, id)
      {w, id, since(mine, first.next_since, "ana")}
    end

    defp wait(w, seconds), do: Clock.set(w.env, DateTime.add(now(w), seconds))

    test "CH19 its archive, undone by a person" do
      {_w, id, second} =
        own_taken_back(&archive/2, &decide(&1, "ana", :undo, &2, %{reason: "By mistake."}))

      assert [%{id: ^id, change: :valid_again, reason: "By mistake."}] = second.top
    end

    test "CH19 its text, put back by a person, with the text it left as the one before" do
      {_w, id, second} =
        own_taken_back(
          &change(&1, &2, "The discount is 15 %."),
          &change(&1, &2, "The discount is 10 %.")
        )

      assert [%{id: ^id, change: :changed} = item] = second.top
      assert item.text == "The discount is 10 %."
      assert item.text_before == "The discount is 15 %."
    end

    test "CH19 what only it changed is still left out, also when it took it back itself" do
      w = world()
      id = claim_in(w, "The discount is 10 %.")
      later(w)
      mine = key(w, "k1")
      from = now(w)
      wait(w, 600)
      archive(mine, id)
      wait(w, 600)
      decide(mine, "ana", :undo, id, %{reason: "Mine."})
      wait(w, 600)
      change(mine, id, "The discount is 15 %.")

      assert %{no_changes: true} = since(mine, from, "ana")
      assert ids(since(key(w, "k2"), from, "ana")) == [id]
    end

    test "CH19 another key and a person are not its own: nothing of what they left is compared" do
      {_w, _id, second} =
        own_taken_back(fn _mine, _id -> :nothing end, fn w, id ->
          archive(key(w, "k2"), id)
          decide(w, "ana", :undo, id, %{reason: "By mistake."})
        end)

      assert %{no_changes: true} = second
    end

    test "CH19 what it left in an area it no longer sees is not compared with" do
      w = world()
      id = claim_in(w, "The margin is 20 %.", "projects", visibility: "internal")
      later(w)
      mine = key(w, "k1")
      from = now(w)
      wait(w, 600)
      move(mine, id, "vault")
      change(mine, id, "The margin is 25 %.", "marta", "marta")
      wait(w, 3600)
      change(w, id, "The margin is 20 %.", "marta", "marta")
      move(w, id, "projects")

      assert %{no_changes: true} = since(mine, from, "pedro")
    end

    test "CH19 many writes of its own are one basis for each state they left" do
      w = world()
      id = claim_in(w, "The discount is 10 %.")
      later(w)
      mine = key(w, "k1")

      for n <- 1..6 do
        wait(w, 600)
        change(mine, id, "The discount is #{if rem(n, 2) == 0, do: 10, else: 15} %.")
      end

      events = Env.db(w.d.scope).events
      pairs = for %{data: %{via_id: "k1"}, stream: "claim:" <> of, at: at} <- events, do: {of, at}
      # several events for each write, two states in all
      assert length(pairs) >= 6
      assert [_, _] = w.d.claims.states_at(w.d.scope, pairs, nil)[id]
    end
  end

  describe "dated by a clock that moves at every reading" do
    defp ticking, do: tap(world(), &Clock.tick(&1.env))

    defp contradiction(w, a, b) do
      cmd = %{
        request_id: req(),
        id: a,
        against: b,
        type: :contradiction,
        reason: "Both cannot be."
      }

      {:ok, %{dispute_id: id}} = Dispute.run(w.d, "rosa", cmd)
      id
    end

    test "CH19 the other claim of a dispute it upheld, disputed again by a person" do
      w = ticking()
      a = claim_in(w, "The discount is 10 %.")
      b = claim_in(w, "The discount is 15 %.")
      later(w)
      from = now(w)
      upheld = contradiction(w, a, b)
      later(w)
      mine = key(w, "k1")
      first = since(mine, from, "ana")
      Clock.set(w.env, DateTime.add(now(w), 600))
      decide(mine, "ana", :archive, upheld, %{reason: "The first one is old."})
      Clock.set(w.env, DateTime.add(now(w), 3600))
      dispute(w, b)

      assert [%{id: ^b, change: :disputed}] = since(mine, first.next_since, "ana").top
    end

    # x depends on the claim the key archives, b on x; x is purged, so the cascade no longer reaches b,
    # which still holds the cause of the dispute
    for type <- [:depends_on, :uses] do
      test "CH19 the other claim the cascade no longer reaches by #{type}, disputed again" do
        w = ticking()
        entity = client(w)
        a = claim_in(w, "The fee is 10 %.", "projects")
        x = claim_in(w, "Acme pays late.", "projects")
        b = claim_in(w, "The fee is 15 %.", "projects")
        {:ok, _} = Hang.run(w.d, "marta", %{request_id: req(), id: entity, target: x})

        for {from, to} <- [{x, a}, {b, x}] do
          cmd = %{request_id: req(), from: from, to: to, type: unquote(type)}
          {:ok, _} = Link.run(w.d, "marta", cmd)
        end

        later(w)
        from = now(w)
        upheld = contradiction(w, a, b)
        purge(w, entity)
        assert w.d.claims.get(w.d.scope, x) == nil
        later(w)
        mine = key(w, "k1")
        first = since(mine, from, "marta")
        Clock.set(w.env, DateTime.add(now(w), 600))
        decide(mine, "marta", :archive, upheld, %{reason: "The first one is old."})
        assert w.d.claims.get(w.d.scope, b).state == :active
        Clock.set(w.env, DateTime.add(now(w), 3600))
        dispute(w, b)

        assert [%{id: ^b, change: :disputed}] = since(mine, first.next_since, "marta").top
      end
    end

    # the key knows the state an operation left only if no save of it is later than its last event
    test "CH19 no use case saves a claim after the last event it leaves of it" do
      w = ticking()
      [a, b, c, e] = for n <- 1..4, do: claim_in(w, "Rule #{n} of the area.")
      base = claim_in(w, "The base rule.")
      depend(w, a, base)

      covered = fn run, ids -> assert ids -- dated_last(w, run) == [] end

      covered.(fn -> change(w, c, "Rule 3, rewritten.") end, [c])
      covered.(fn -> move(w, e, "projects", "ana") end, [e])
      covered.(fn -> archive(w, base) end, [base, a])
      covered.(fn -> decide(w, "ana", :undo, base, %{reason: "Back."}) end, [base, a])
      covered.(fn -> decide(w, "ana", :renew, c) end, [c])
      covered.(fn -> decide(w, "ana", :merge, c, %{merge_into: b}) end, [c])
      covered.(fn -> dispute(w, base) end, [base, a])

      doubt = fn id -> hd(w.d.disputes.find_open_involving(w.d.scope, id)).id end
      covered.(fn -> decide(w, "ana", :approve, doubt.(base)) end, [base, a])

      covered.(fn -> contradiction(w, b, base) end, [b, base, a])
      covered.(fn -> decide(w, "ana", :approve, doubt.(b)) end, [b, base, a])
      contradiction(w, b, base)

      covered.(
        fn -> decide(w, "ana", :archive, doubt.(b), %{reason: "Old."}) end,
        [b, base, a]
      )

      short = claim_in(w, "A rule for a while.")
      decide(w, "ana", :renew, short, %{valid_until: DateTime.add(now(w), 60)})
      depend(w, a, short)
      Clock.set(w.env, DateTime.add(now(w), 4000))
      covered.(fn -> ExpireClaims.run(w.d) end, [short, a])
    end

    # the claims `run` saved and left an event of, none of them saved after the last one
    defp dated_last(w, run) do
      before = Env.db(w.d.scope)
      run.()
      db = Env.db(w.d.scope)
      events = Enum.filter(db.events -- before.events, &(&1.type in @types))

      for {id, saves} <- Enum.group_by(db.claim_states -- before.claim_states, & &1.id),
          dates = for(event <- events, of?(w, event, id), do: event.at),
          dates != [] do
        saved = saves |> Enum.map(& &1.recorded_at) |> Enum.max(DateTime)
        last = Enum.max(dates, DateTime)
        refute DateTime.after?(saved, last), "#{id} is saved after its last event"
        id
      end
    end

    defp of?(_w, %{stream: "claim:" <> of}, id), do: of == id

    defp of?(w, %{stream: "dispute:" <> dispute}, id) do
      record = w.d.disputes.get(w.d.scope, dispute)
      id in [record.claim, record.against]
    end

    defp of?(_w, _event, _id), do: false
  end

  describe "a claim born after the date" do
    test "CH3 is new before it is changed, moved or valid again, unless it cannot be taken as good" do
      w = world()
      from = now(w)
      Clock.set(w.env, DateTime.add(from, 60))
      id = claim_in(w, "A rule of the margin.")
      Clock.set(w.env, DateTime.add(now(w), 60))
      change(w, id, "A rule of the margin, rewritten.")

      assert %{top: [%{change: :new, also: [:changed]}], areas: [%{changes: %{"new" => 1}}]} =
               since(w, from)

      archive(w, id)
      assert [%{change: :archived}] = since(w, from).top
    end
  end

  describe "stored events that are old or purged" do
    test "CH11 events with no data, or part of it, are read and never raise" do
      w = world()
      arrived = claim_in(w, "The margin is 20 %.", "vault", visibility: "internal")
      moved = claim_in(w, "Logbooks are kept.")
      archived = claim_in(w, "A rule that goes.")
      old = claim_in(w, "A rule older than its saves.")
      later(w)

      Env.update_db(w.d.scope, fn db ->
        %{db | claim_states: Enum.reject(db.claim_states, &(&1.id == old))}
      end)

      from = now(w)
      later(w)
      move(w, arrived, "projects")
      move(w, moved, "projects", "ana")
      archive(w, archived)
      decide(w, "ana", :renew, old)

      broken =
        for claim <- [arrived, moved, archived, old],
            type <- @types,
            data <- [
              nil,
              %{},
              %{from: "vault"},
              %{to: "projects"},
              %{reason: 7, from: nil, to: nil}
            ] do
          %{
            id: req(),
            type: type,
            at: now(w),
            actor: "ana",
            area: "projects",
            stream: "claim:#{claim}",
            data: data
          }
        end

      for events <- [broken, Enum.map(broken, &%{&1 | area: nil})] do
        Env.update_db(w.d.scope, fn db -> %{db | events: events} end)
        assert %{top: [_ | _]} = since(w, from)
        assert %{changes: [_ | _]} = catch_up(w, "pedro", %{since: from, area: "projects"})
      end
    end
  end

  describe "a claim that was out of sight at the date" do
    test "CH18 back and archived since, it is told as archived, with nothing of where it was" do
      w = world()
      id = claim_in(w, "The margin is 20 %.", "projects", visibility: "internal")
      later(w)
      move(w, id, "vault")
      later(w)
      from = now(w)
      later(w)
      move(w, id, "projects")
      archive(w, id, "marta", "Dropped.")

      assert [%{id: ^id, change: :archived, area: "projects"} = item] = since(w, from).top
      for key <- [:text_before, :moved_from, :reason, :also], do: refute(Map.has_key?(item, key))
    end
  end

  describe "whose changes" do
    defp mine_world do
      w = world()
      id = claim_in(w, "Walls are 30 cm thick.")
      later(w)
      from = now(w)
      later(w)
      %{w: w, id: id, from: from}
    end

    test "CH7 a claim that only the calling key changed does not come" do
      %{w: w, id: id, from: from} = mine_world()
      archive(key(w, "k_mine"), id)

      assert %{no_changes: true} = since(key(w, "k_mine"), from, "ana")
      # anybody else is told, and so is the same member from a screen or with no key
      assert ids(since(key(w, "k_other"), from, "ana")) == [id]
      assert ids(since(w, from, "ana")) == [id]
    end

    test "CH7 changed also by another agent of the same person, or by the system, it comes" do
      %{w: w, id: id, from: from} = mine_world()
      decide(key(w, "k_mine"), "ana", :renew, id, %{valid_until: DateTime.add(now(w), 3600)})
      change(key(w, "k_other"), id, "Walls are 35 cm thick.", "ana")
      assert [%{id: ^id, change: :changed}] = since(key(w, "k_mine"), from, "ana").top

      %{w: w, id: id, from: from} = mine_world()
      decide(key(w, "k_mine"), "ana", :renew, id, %{valid_until: DateTime.add(now(w), 3600)})
      later(w)
      {:ok, %{expired: [^id]}} = ExpireClaims.run(w.d)
      assert [%{change: :expired}] = since(key(w, "k_mine"), from, "ana").top
    end

    test "CH7 a person changing it after the key, and a dispute opened by another, are told" do
      %{w: w, id: id, from: from} = mine_world()
      change(key(w, "k_mine"), id, "Walls are 35 cm thick.", "ana")
      dispute(w, id)

      assert [%{id: ^id, change: :disputed, also: [:changed]}] =
               since(key(w, "k_mine"), from, "ana").top

      %{w: w, id: id, from: from} = mine_world()
      dispute(key(w, "k_mine"), id, "ana")
      assert %{no_changes: true} = since(key(w, "k_mine"), from, "ana")
    end

    test "CH7 what the key's archive of a base put in doubt is the key's change too" do
      w = world()
      base = claim_in(w, "The base rule about roof slabs.")
      dependent = claim_in(w, "A quote that assumes the base rule.")
      depend(w, dependent, base)
      later(w)
      from = now(w)
      later(w)
      archive(key(w, "k_mine"), base)

      # the cascade is of the key that archived: its events carry it (`via_id`)
      assert [%{data: %{via_id: "k_mine"}}] =
               Enum.filter(Env.db(w.d.scope).events, &(&1.type == "ClaimMarkedSuspect"))

      assert %{no_changes: true} = since(key(w, "k_mine"), from, "ana")
      assert Enum.sort(ids(since(key(w, "k_other"), from, "ana"))) == Enum.sort([base, dependent])
    end

    test "CH7 a change with no event to say who made it is told" do
      %{w: w, id: id, from: from} = mine_world()
      archive(key(w, "k_mine"), id)
      Env.update_db(w.d.scope, fn db -> %{db | events: []} end)

      assert ids(since(key(w, "k_mine"), from, "ana")) == [id]
    end
  end

  describe "what the reader sees today" do
    test "CH9 from a hidden area it comes as new, with no origin and no text before" do
      w = world()
      # for every person, in an area only partners see: what hides it is the area
      id = claim_in(w, "The margin of the vault is 20 %.", "vault", visibility: "internal")
      later(w)
      from = now(w)
      later(w)
      change(w, id, "The margin of the vault is 25 %.", "marta", "marta")
      move(w, id, "projects")
      dispute(w, id, "marta", "Doubted since it left the vault.")

      assert [%{id: ^id, change: :disputed, also: [:new]} = item] = since(w, from).top
      assert item.area == "projects"

      for key <- [:text_before, :moved_from, :reason],
          do: refute(Map.has_key?(item, key), inspect(item))

      # who reads both sees the move and the text before
      assert [
               %{
                 moved_from: "vault",
                 text_before: "The margin of the vault is 20 %.",
                 reason: "Doubted since it left the vault."
               }
             ] = since(w, from, "marta").top
    end

    test "CH9 moved to a hidden area it is not mentioned" do
      w = world()
      id = claim_in(w, "Projects keep a logbook.", "projects")
      later(w)
      from = now(w)
      later(w)
      move(w, id, "vault")

      assert %{no_changes: true} = result = since(w, from)
      refute inspect(result) =~ id
      assert ids(since(w, from, "marta")) == [id]
    end

    test "CH9 through a hidden area, the reason given there is not told" do
      w = world()
      id = claim_in(w, "Projects keep a logbook.", "projects")
      later(w)
      from = now(w)
      later(w)
      move(w, id, "vault")
      later(w)
      move(w, id, @area)

      assert [item] = since(w, from).top
      assert %{id: ^id, change: :moved, moved_from: "projects"} = item
      refute Map.has_key?(item, :reason)
    end

    test "CH9 between two pages a claim that leaves for a hidden area is no longer told" do
      w = world()
      from = now(w)
      later(w)
      ids = for n <- 1..3, do: claim_in(w, "Projects rule number #{n}.", "projects")
      first = catch_up(w, "pedro", %{since: from, area: "projects", limit: 2})
      [gone] = ids -- ids(first)
      later(w)
      move(w, gone, "vault")

      second = catch_up(w, "pedro", %{area: "projects", cursor: first.next_cursor})
      assert second.changes == []
      refute inspect(second) =~ gone
    end

    test "CH10 an area opened to the reader within the period is not told whole" do
      w = world()
      old = claim_in(w, "An old secret of the vault.", "vault")
      touched = claim_in(w, "Another secret of the vault.", "vault")
      later(w)
      from = now(w)
      later(w)
      change(w, touched, "Another secret, revised.", "marta", "marta")
      new = claim_in(w, "A new secret of the vault.", "vault")

      assert %{no_changes: true} = since(w, from)

      Env.update_net(w.d.scope, fn net ->
        update_in(net.actors["pedro"].roles, &["role:partner" | &1])
      end)

      result = since(w, from)
      assert Enum.sort(ids(result)) == Enum.sort([touched, new])
      refute old in ids(result)
    end

    test "CH11 a reason, a cause or a merge that names a hidden claim does not give its id" do
      w = world()
      hidden = claim_in(w, "The vault rule about roofs.", "vault")
      shown = claim_in(w, "A rule that relies on the vault one.")
      other = claim_in(w, "A rule that goes away.")
      merged = claim_in(w, "A rule merged into the vault one.", "projects")

      {:ok, _} =
        Link.run(w.d, "marta", %{request_id: req(), from: shown, to: hidden, type: :uses})

      later(w)
      from = now(w)
      later(w)
      archive(w, hidden, "marta")
      archive(w, other, "ana", "Replaced by #{hidden}, see #{shown}.")
      target = claim_in(w, "The vault merge target.", "vault")
      decide(w, "marta", :merge, merged, %{merge_into: target})

      result = since(w, from)
      # as history does: a cause whose root is hidden is not there
      assert %{change: :in_doubt} = put = one(result.top, shown)
      refute Map.has_key?(put, :causes)
      assert %{reason: reason} = one(result.top, other)
      assert reason == "Replaced by (a claim you cannot see), see #{shown}."
      refute Map.has_key?(one(result.top, merged), :merged_into)

      for id <- [hidden, target], do: refute(inspect(result, limit: :infinity) =~ ~s("#{id}"))
    end

    test "CH9 the reason of a dispute against a hidden claim is not told" do
      w = world()
      hidden = claim_in(w, "The vault says 8 cm.", "vault")
      shown = claim_in(w, "The wool is 12 cm thick.", "projects")
      later(w)
      from = now(w)
      later(w)

      {:ok, _} =
        Dispute.run(w.d, "marta", %{
          request_id: req(),
          id: shown,
          type: :contradiction,
          against: hidden,
          reason: "The vault says 8 cm."
        })

      assert [item] = since(w, from).top
      assert item.change == :disputed
      refute Map.has_key?(item, :reason)
    end

    test "CH11 a resolved dispute against a hidden claim gives no reason either" do
      w = world()
      hidden = claim_in(w, "The vault says 8 cm.", "vault")
      shown = claim_in(w, "The wool is 12 cm thick.", "projects")

      {:ok, %{dispute_id: dispute}} =
        Dispute.run(w.d, "marta", %{
          request_id: req(),
          id: shown,
          type: :contradiction,
          against: hidden,
          reason: "The vault says 8 cm."
        })

      later(w)
      from = now(w)
      later(w)
      decide(w, "marta", :approve, dispute, %{reason: "The vault was wrong: 8 cm it is not."})

      assert [%{id: ^shown, change: :valid_again} = item] = since(w, from).top
      refute Map.has_key?(item, :reason)
    end

    test "CH11 an old reason does not explain a later change" do
      w = world()
      id = claim_in(w, "Gutters are cleaned in October.")
      later(w)
      archive(w, id, "ana", "Obsolete.")
      decide(w, "ana", :undo, id, %{reason: "By mistake."})
      decide(w, "ana", :renew, id, %{valid_until: DateTime.add(now(w), 60)})
      Clock.set(w.env, DateTime.add(now(w), 120))
      {:ok, %{expired: [^id]}} = ExpireClaims.run(w.d)
      later(w)
      mid = now(w)
      later(w)
      decide(w, "ana", :renew, id)

      assert [%{change: :valid_again} = item] = since(w, mid).top
      refute Map.has_key?(item, :reason)
    end

    test "CH11 a move through two areas gives the reason of the last one, or none" do
      w = world()
      id = claim_in(w, "Logbooks are kept.")
      back = claim_in(w, "Site diaries are kept.", "projects")
      later(w)
      from = now(w)
      later(w)
      # a move that waits for approval leaves no reason; one made at once does
      move(w, id, "regulations", "marta", "First, it is a regulation.")
      move(w, back, @area, "marta", "First, to the builders.")
      later(w)
      move(w, id, "projects", owner_of("regulations"), "Then, to the projects.")
      move(w, back, "regulations", "marta", "Then, it is a regulation.")

      told = since(w, from).top

      assert %{moved_from: @area, area: "projects", reason: "Then, to the projects."} =
               one(told, id)

      assert %{moved_from: "projects", area: "regulations"} = gone = one(told, back)
      refute Map.has_key?(gone, :reason)
    end

    test "CH9 one that came from a hidden area is dated when it came, not at its last save" do
      w = world()
      id = claim_in(w, "The margin is 20 %.", "vault", visibility: "internal")
      later(w)
      from = now(w)
      later(w)
      move(w, id, "projects")
      came = now(w)
      later(w)
      decide(w, "marta", :renew, id)

      assert [%{id: ^id, change: :new, at: ^came}] = since(w, from).top
    end

    test "CH12 what an entity deletion purged does not come, nor its text before" do
      w = world()

      entity = client(w)

      id = claim_in(w, "Acme Corp pays in thirty days.", "projects")
      {:ok, _} = Hang.run(w.d, "marta", %{request_id: req(), id: entity, target: id})
      later(w)
      from = now(w)
      later(w)
      change(w, id, "Acme Corp pays in sixty days.", "marta", "marta")
      assert ids(since(w, from)) == [id]

      purge(w, entity)

      assert w.d.claims.get(w.d.scope, id) == nil
      assert %{no_changes: true} = result = since(w, from)
      refute inspect(result) =~ "Acme"
    end
  end

  describe "period and nextSince" do
    test "CH13 seven days without since, and the answer says so" do
      w = world()
      claim_in(w, "Old enough to be left out.")
      later(w, 8)
      new = claim_in(w, "Recent enough to be told.")

      result = catch_up(w)
      assert ids(result) == [new]
      assert result.since == DateTime.add(now(w), -7 * 86_400)
      assert result.period =~ "last 7 days"
      refute Map.has_key?(since(w, @start), :period)
    end

    test "CH13 90 days back is accepted; one second more, a future date and what is not a date, not" do
      w = world()
      at = &DateTime.add(now(w), &1)

      assert %{no_changes: true} = since(w, at.(-90 * 86_400))
      later(w)

      for bad <- [at.(-90 * 86_400 - 1), at.(-91 * 86_400), at.(1), at.(3600)],
          do: assert(refused(w, "pedro", %{since: bad}).code == :invalid_input)

      assert refused(w, "pedro", %{since: ~U[-9999-01-01 00:00:00Z]}).message =~ "90 days"
      assert refused(w, "pedro", %{since: ~U[9999-01-01 00:00:00Z]}).message =~ "future"
      assert refused(w, "pedro", %{since: "since Thursday"}).code == :invalid_input
    end

    test "CH13 an area that is not seen is refused as one that does not exist" do
      w = world()
      hidden = refused(w, "pedro", %{area: "vault"})
      missing = refused(w, "pedro", %{area: "nowhere"})

      assert hidden.code == :area_not_found and missing.code == :area_not_found
      assert String.replace(hidden.message, "vault", "nowhere") == missing.message
      assert %{no_changes: true} = catch_up(w, "marta", %{area: "vault"})
    end

    test "CH14 the same since gives the same; nextSince with nothing new says there are no changes" do
      w = world()
      from = now(w)
      later(w)
      claim_in(w, "Stairs have two handrails.")
      later(w)

      first = since(w, from)
      assert first == since(w, from)
      assert first.next_since == DateTime.add(now(w), -300)

      again = since(w, first.next_since)
      assert %{no_changes: true, message: "No changes since " <> _} = again
      assert DateTime.after?(again.next_since, first.next_since) == false

      later(w)
      third = since(w, again.next_since)
      assert %{no_changes: true} = third
      assert DateTime.after?(third.next_since, again.next_since)
    end

    test "CH14 a change within the margin comes again, and none is lost" do
      w = world()
      later(w)
      id = claim_in(w, "Stairs have two handrails.")

      first = since(w, DateTime.add(now(w), -3600))
      assert ids(first) == [id]
      assert ids(since(w, first.next_since)) == [id]

      # a change dated before the answer, saved after it: it is after nextSince
      Clock.set(w.env, DateTime.add(now(w), -240))
      late = claim_in(w, "Saved while the answer was on its way.")
      Clock.set(w.env, DateTime.add(now(w), 3600))
      assert late in ids(since(w, first.next_since))
    end
  end

  describe "summary and pages" do
    test "CH15 the ten most important, how many more, and long texts cut in the summary only" do
      w = world()
      from = now(w)
      later(w)
      long = "Roofs " <> String.duplicate("é", 400)
      id = claim_in(w, long)
      for n <- 1..11, do: claim_in(w, "Short rule number #{n}.")

      later(w)
      result = since(w, from)
      assert length(result.top) == 10 and result.more == 2 and result.total == 12

      assert [item] = detail(w, from) |> Enum.filter(&(&1.id == id))
      assert item.text == long
      refute Map.has_key?(item, :cut)

      later(w)
      dispute(w, id)
      assert %{id: ^id, cut: true, text: cut} = hd(since(w, from).top)
      assert length(String.codepoints(cut)) == 281
      assert String.ends_with?(cut, "…")
    end

    test "CH15 25 changes come in pages, each once, also when one more happens between two" do
      w = world()
      old = for n <- 1..3, do: claim_in(w, "Old rule #{n} about roofs.")
      later(w)
      from = now(w)

      new =
        for n <- 1..25 do
          Clock.set(w.env, DateTime.add(now(w), 60))
          claim_in(w, "New rule number #{n}.")
        end

      later(w)
      first = catch_up(w, "pedro", %{since: from, area: @area})
      assert length(first.changes) == 20 and first.total == 25
      assert first.note =~ "nextSince"
      refute Map.has_key?(first, :next_since)

      # between the pages: a new claim, and a change of one already shown and of one not yet shown
      later(w)
      extra = claim_in(w, "Added between two pages.")
      archive(w, hd(first.changes).id)
      archive(w, List.first(new))
      archive(w, hd(old))

      # the period is the first one's: another one with its cursor is refused, never ignored
      other = %{area: @area, cursor: first.next_cursor, since: now(w)}

      assert %{code: :invalid_input, message: "since is not that of the cursor" <> _} =
               refused(w, "pedro", other)

      second = catch_up(w, "pedro", %{area: @area, cursor: first.next_cursor, since: first.since})
      refute Map.has_key?(second, :next_cursor)
      assert DateTime.compare(second.since, from) == :eq

      seen = ids(first) ++ ids(second)
      assert Enum.sort(seen) == Enum.sort(new)
      refute extra in seen
      assert Enum.all?(second.changes, &(&1.change == :new))
    end

    test "CH15 limit from 1 to 50; a cursor or a limit without area, and a forged cursor, are refused" do
      w = world()
      from = now(w)
      later(w)
      for n <- 1..3, do: claim_in(w, "Rule number #{n}.")
      page = catch_up(w, "pedro", %{since: from, area: @area, limit: 2})
      assert length(page.changes) == 2
      cursor = page.next_cursor

      for bad <- [0, 51],
          do:
            assert(
              refused(w, "pedro", %{since: from, area: @area, limit: bad}).code == :invalid_input
            )

      for cmd <- [%{limit: 2}, %{cursor: cursor}],
          do: assert(refused(w, "pedro", cmd).code == :invalid_input)

      forged =
        for term <- [
              {:catch_up, {"2026", 1, "a", {0, 0, 0, "x"}}},
              {:catch_up, {-1.0e30, 0, @area, {0, 0, 0, "x"}}},
              {:catch_up, {0, 0, @area, {0, 0, 0, "x"}}},
              {:catch_up, {10 ** 30, 10 ** 30, @area, {0, 0, 0, "x"}}},
              {:catch_up,
               {DateTime.to_unix(from, :microsecond), 10 ** 30, @area, {0, 0, 0, "x"}}},
              {:catch_up, %{}},
              {:claims, 1}
            ],
            do: Base.url_encode64(:erlang.term_to_binary(term), padding: false)

      other_area = catch_up(w, "marta", %{since: from, area: "projects"})
      assert other_area.no_changes

      for bad <- ["nonsense", "" | forged],
          do:
            assert(
              refused(w, "pedro", %{area: @area, cursor: bad}).code == :invalid_cursor,
              inspect(bad)
            )

      assert refused(w, "pedro", %{area: "projects", cursor: cursor}).code == :invalid_cursor
    end

    test "CH16 it calls no model" do
      w = world()
      from = now(w)
      later(w)
      claim_in(w, "Stairs have two handrails.")

      quiet = %{w | d: %{w.d | llm: NoModel, embedder: NoModel, judge: NoModel}}
      assert [_] = since(quiet, from).top
    end
  end
end
