defmodule Tejente.Knowledge.PendingNextChangeTest do
  # PF23, PF25, PF26 (SPRINT-159): the next instant of each source is kept with the tray, and a change
  # computes only that of the sources it touched. Over in-memory adapters.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, except: [claim: 2]
  import Tejente.Knowledge.Test.Contracts.Helpers, only: [claim: 2]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Documents.Application.{Deposit, ShareDocument}
  alias Tejente.Knowledge.Entities.Application.DeclareType
  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, Send}

  alias Tejente.Knowledge.Pending.Application.{
    ApplyChanges,
    Pending,
    Rebuild,
    Sources,
    Trays,
    Verify
  }

  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.Test.InMemory.{ClaimStore, Clock, TrayStore}
  alias Tejente.Knowledge.Work.Application.{Close, Create, Update}

  @area "projects"
  @actor "marta"
  @key %{key: "claude", key_id: "k-claude"}
  @muse %{key: "muse", key_id: "k-muse"}
  @all Enum.map(Sources.all(), & &1.permission())
  @day 86_400

  defmodule Counting do
    @moduledoc "The claim store counting the claims it hands out."
    def rows, do: Process.get(__MODULE__, 0)

    def get(r, id), do: count(ClaimStore.get(r, id))
    def get_many(r, ids), do: count(ClaimStore.get_many(r, ids))
    def list(r, f), do: count(ClaimStore.list(r, f))

    def list_by_expiry(r, areas, states, from, limit),
      do: count(ClaimStore.list_by_expiry(r, areas, states, from, limit))

    defp count(found) do
      Process.put(__MODULE__, rows() + length(List.wrap(found)))
      found
    end
  end

  defp world do
    w = Tejente.Knowledge.Test.Fixture.setup([])
    %{w | d: %{w.d | trays: TrayStore}}
  end

  defp opts, do: Map.put(@key, :permissions, @all)
  defp now(w), do: w.d.clock.now(w.d.scope)
  defp from_now(w, days, extra \\ 0), do: DateTime.add(now(w), days * @day + extra)

  defp write(w, fun), do: w.d.uow.in_area(w.d.scope, @area, fun)

  defp apply!(w) do
    {:ok, result} = ApplyChanges.run(w.d)
    assert result.failed == []
    result
  end

  defp tray_of(w) do
    {:ok, _} = Pending.run(w.d, @actor, %{}, opts())
    apply!(w)
    w
  end

  defp tray(w), do: TrayStore.get(w.d.scope, "k-claude")

  defp instant(nil), do: nil
  defp instant(at), do: DateTime.to_unix(at, :microsecond)

  defp dates(tray),
    do:
      {instant(tray.due_at),
       Map.new(tray.next_by_source || %{}, fn {k, v} -> {k, instant(v)} end)}

  # what the events kept against what a full rebuild gives
  defp assert_as_rebuilt(w, after_what) do
    kept = dates(tray(w))
    assert :built = Rebuild.key(w.d, "k-claude")
    assert {after_what, kept} == {after_what, dates(tray(w))}
  end

  # ── what the sources wait for by the clock ────────────────────────────────────────────────

  defp save_claim(w, id, days, fields \\ []) do
    fields =
      [area: @area, state: :active, valid_until: from_now(w, days), owner: @actor] ++ fields

    :ok = write(w, &w.d.claims.save(&1, claim(id, fields)))
    id
  end

  defp handoff(w) do
    cmd = %{request_id: req(), to: @actor, area: @area, text: "Please look at zone B."}
    {:ok, sent} = Send.run(w.d, "pedro", cmd, @muse)
    sent.handoff_id
  end

  defp document(w) do
    {:ok, %{document_id: id}} =
      Deposit.run(
        w.d,
        "pedro",
        %{
          request_id: req(),
          area: @area,
          title: "Minutes",
          text: "x",
          share_with: [@actor],
          share_until: from_now(w, 200)
        },
        @muse
      )

    id
  end

  defp work(w) do
    {:ok, r} =
      Create.run(
        w.d,
        "pedro",
        %{request_id: req(), area: @area, title: "Check the anchors", assignees: [@actor]},
        @muse
      )

    r.work_id
  end

  defp pointer(w) do
    {:ok, _} =
      DeclareType.run(w.d, @actor, %{
        request_id: req(),
        area: @area,
        name: "sistema",
        kind: :system
      })

    {:ok, %{entity_id: erp}} =
      Tejente.Knowledge.Entities.Application.Create.run(w.d, @actor, %{
        request_id: req(),
        area: @area,
        type: "sistema",
        name: "ERP"
      })

    {:ok, r} =
      ProposePointer.run(w.d, "pedro", %{
        request_id: req(),
        area: @area,
        name: "Client balance",
        description: "What a client owes.",
        destination: erp,
        mcp: %{name: "erp-mcp"},
        tool: "get_client"
      })

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, @actor, %{request_id: req(), ids: [r.pointer_id], action: :approve})

    r.pointer_id
  end

  # one thing of each source that waits for the clock, and the move of its instant to `days` from now
  defp timed_world do
    w = world()
    claim = save_claim(w, "claim_timed", 100)
    handoff = handoff(w)
    document = document(w)
    work = work(w)
    pointer = pointer(w)

    moves = %{
      expiring: fn w, offset ->
        save_claim(w, claim, 60, valid_until: from_now(w, 60, -offset))
      end,
      handoff: fn w, offset ->
        h = w.d.handoffs.get(w.d.scope, handoff)
        write(w, &w.d.handoffs.save(&1, %{h | expires_at: from_now(w, 6, -offset)}))
      end,
      document: fn w, offset ->
        doc = w.d.documents.get(w.d.scope, document)
        shares = Enum.map(doc.share_with, &%{&1 | until: from_now(w, 150, -offset)})
        write(w, &w.d.documents.save(&1, %{doc | share_with: shares}))
      end,
      work: fn w, offset ->
        found = w.d.work.get(w.d.scope, work)
        write(w, &w.d.work.save(&1, %{found | expected_at: from_now(w, 40, -offset)}))
      end,
      pointer: fn w, offset ->
        p = w.d.pointers.get(w.d.scope, pointer)
        write(w, &w.d.pointers.save(&1, %{p | last_verified_at: from_now(w, 0, -offset)}))
      end
    }

    w = tray_of(w)
    Enum.each(moves, fn {_, move} -> move.(w, 0) end)
    assert :built = Rebuild.key(w.d, "k-claude")
    {w, moves}
  end

  test "PF23 after each type of event of the sources the instants are those of a full rebuild" do
    {w, moves} = timed_world()
    timed = Enum.filter(Sources.all(), &Trays.timed?/1)

    # a source that starts to wait for the clock needs its move here
    assert Enum.sort(Enum.map(timed, & &1.type())) == Enum.sort(Map.keys(moves))
    assert Enum.all?(Map.values(tray(w).next_by_source), & &1)

    types = Sources.all() |> Enum.flat_map(& &1.events()) |> Enum.uniq() |> Enum.sort()

    for {type, n} <- Enum.with_index(types, 1) do
      followers = for s <- timed, type in s.events(), do: s.type()
      before = tray(w).next_by_source

      # only what the event is about changes
      Enum.each(followers, &moves[&1].(w, n * 60))
      :ok = write(w, &TrayStore.note(&1, type))
      apply!(w)

      for source <- followers do
        assert {type, source, instant(tray(w).next_by_source[source])} !=
                 {type, source, instant(before[source])}
      end

      assert_as_rebuilt(w, type)
    end
  end

  test "PF23 a change computes the instants of the sources it touched and keeps the others" do
    {w, moves} = timed_world()
    before = tray(w).next_by_source

    # nothing tells of these: kept as they were
    moves.expiring.(w, 3_600)
    moves.document.(w, 3_600)
    :ok = write(w, &TrayStore.note(&1, "DocumentShared"))
    apply!(w)

    assert instant(tray(w).next_by_source.expiring) == instant(before.expiring)
    assert instant(tray(w).next_by_source.document) != instant(before.document)
  end

  test "PF26 a tray without instants by source computes them all once and keeps the earliest" do
    {w, moves} = timed_world()
    whole = tray(w)

    # as the release before leaves it: no instants, and a `due_at` of its own
    :ok = TrayStore.put(w.d.scope, %{whole | next_by_source: nil}, [], [])
    moves.expiring.(w, 3_600)
    :ok = write(w, &TrayStore.note(&1, "DocumentShared"))
    apply!(w)

    assert map_size(tray(w).next_by_source) == 5
    assert instant(tray(w).due_at) == instant(tray(w).next_by_source.handoff)
    assert_as_rebuilt(w, "a tray without instants")
  end

  test "PF26 verify finds no difference after a mix of operations, and the instants are those of a rebuild" do
    w = tray_of(world())

    published =
      active_claim(w,
        area: @area,
        text: "The sealant is polyurethane.",
        valid_until: from_now(w, 90)
      )

    step = fn name ->
      apply!(w)
      assert_as_rebuilt(w, name)
    end

    step.("published")
    h = handoff(w)
    step.("handoff")
    document = document(w)
    step.("document")
    w1 = work(w)
    step.("work")

    {:ok, _} =
      ShareDocument.run(
        w.d,
        "pedro",
        %{
          request_id: req(),
          document_id: document,
          share_with: [@actor],
          share_until: from_now(w, 20)
        },
        @muse
      )

    step.("share with an end")

    {:ok, _} =
      Update.run(w.d, @actor, %{request_id: req(), id: w1, state: :in_progress}, @key)

    step.("lease taken")
    {:ok, _} = Acknowledge.run(w.d, @actor, %{request_id: req(), handoff_id: h}, @key)
    step.("acknowledged")
    pointer(w)
    step.("pointer")

    decide = fn action, extra ->
      cmd = Map.merge(%{request_id: req(), ids: [published], action: action}, extra)
      assert {:ok, %{results: [%{ok: true}]}} = Decide.run(w.d, @actor, cmd)
    end

    decide.(:renew, %{valid_until: from_now(w, 45)})
    step.("renewed")
    decide.(:archive, %{reason: "Old."})
    step.("archived")

    {:ok, _} =
      Close.run(w.d, "pedro", %{request_id: req(), id: w1, outcome: :rejected, reason: "Not now."})

    step.("closed")

    Clock.advance_days(w.env, 1)
    d = %{w.d | config: %{w.d.config | pending_verify_after_s: 0}}
    assert {:ok, %{checked: 1, repaired: 0}} = Verify.run(d)
  end

  test "PF25 applying a change reads the same claims with 12 and with 200 that end later" do
    read = fn count ->
      w = world()
      for n <- 1..count, do: save_claim(w, "claim_#{n}", 30 + n)
      w = tray_of(w)
      :ok = write(w, &TrayStore.note(&1, "ClaimPublished"))

      before = Counting.rows()
      {:ok, %{written: 1, failed: []}} = ApplyChanges.run(%{w.d | claims: Counting})
      assert instant(tray(w).due_at) == instant(from_now(w, 17))
      Counting.rows() - before
    end

    {small, large} = {read.(12), read.(200)}
    assert small == large
    assert small > 0
  end
end
