defmodule Tejente.Knowledge.PendingTrayTest do
  # PN12–PN18: the prepared trays of `pending` over in-memory adapters.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.AccessRequests.Domain.AccessGrant
  alias Tejente.Knowledge.Claims.Application.{Decide, MoveClaim, Propose}
  alias Tejente.Knowledge.Documents.Application.{Deposit, GetDocument, ShareDocument}
  alias Tejente.Knowledge.Gaps.Application.{ReportGap, UpdateGap}
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, ExpireHandoffs, Reply, Send}
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Rebuild, Sources, Verify}
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env, TrayStore}
  alias Tejente.Knowledge.Work.Application.{Close, Create}

  @area "building-solutions"
  @key %{key: "claude", key_id: "k-claude"}
  @all Enum.map(Sources.all(), & &1.permission())

  defmodule NoTables do
    @moduledoc "Every source table refused: what is read through it fails the test."
    def list(_, _), do: refuse()
    def get(_, _), do: refuse()
    def list_due(_, _), do: refuse()
    def list_versions(_, _), do: refuse()
    def first_of(_, _, _), do: refuse()

    defp refuse, do: raise("a source table was read")
  end

  defp world(opts \\ []) do
    w = Tejente.Knowledge.Test.Fixture.setup(opts)
    %{w | d: %{w.d | trays: TrayStore}}
  end

  defp opts(extra \\ %{}), do: Map.merge(Map.put(@key, :permissions, @all), extra)

  defp pending(w, actor, cmd \\ %{}, opts \\ %{}),
    do: Pending.run(w.d, actor, cmd, opts(opts))

  defp items(w, actor, cmd \\ %{}) do
    {:ok, %{groups: groups}} = pending(w, actor, cmd)
    Enum.flat_map(groups, & &1.items)
  end

  defp listed(w, actor), do: w |> items(actor) |> Enum.map(&{&1.type, &1.id}) |> Enum.sort()

  # the first call of a key reads the sources and asks for its tray; the process builds it
  defp tray_of(w, actor \\ "ana") do
    {:ok, _} = pending(w, actor)
    apply!(w)
    w
  end

  defp apply!(w) do
    {:ok, result} = ApplyChanges.run(w.d)
    assert result.failed == []
    result
  end

  defp stored(w, key \\ "k-claude"),
    do: w.d.scope |> TrayStore.items(key) |> Enum.map(&{&1.type, &1.id}) |> Enum.sort()

  defp full(w, key \\ "k-claude"),
    do: w.d.scope |> TrayStore.items(key) |> Enum.sort_by(&{&1.type, &1.id})

  defp propose(w, text) do
    {:ok, r} = Propose.run(w.d, "pedro", cmd(area: @area, text: text))
    r.claim_id
  end

  defp handoff(w, from, to, extra \\ %{}) do
    cmd =
      Map.merge(%{request_id: req(), to: to, area: @area, text: "Please look at zone B."}, extra)

    {:ok, sent} = Send.run(w.d, from, cmd, %{key: "muse", key_id: "k-muse"})
    sent.handoff_id
  end

  defp ack(w, actor, id),
    do: Acknowledge.run(w.d, actor, %{request_id: req(), handoff_id: id}, @key)

  defp work(w, assignees) do
    {:ok, r} =
      Create.run(
        w.d,
        "pedro",
        %{request_id: req(), area: @area, title: "Check the anchors", assignees: assignees},
        %{key: "muse", key_id: "k-muse"}
      )

    r.work_id
  end

  defp approve(w, id),
    do: Decide.run(w.d, "ana", %{request_id: req(), ids: [id], action: :approve})

  test "PN12 the first call reads the tables and asks for the tray, which holds ids and no text" do
    w = world()
    claim = propose(w, "Facades of zone B use 8 cm of wool.")

    assert [%{id: ^claim}] = items(w, "ana")
    assert %{ready: false} = TrayStore.get(w.d.scope, "k-claude")

    apply!(w)
    assert %{ready: true} = TrayStore.get(w.d.scope, "k-claude")
    assert [%{id: ^claim, summary: nil, closes_with: nil, raw: nil}] = full(w)
    assert [%{id: ^claim, summary: "Proposal: Facades" <> _}] = items(w, "ana")
  end

  test "PN13 a handoff enters when it arrives and leaves when it is acknowledged" do
    w = tray_of(world())
    assert stored(w) == []

    id = handoff(w, "pedro", "ana")
    apply!(w)
    assert stored(w) == [handoff: id]
    assert listed(w, "ana") == [handoff: id]

    {:ok, _} = ack(w, "ana", id)
    apply!(w)
    assert stored(w) == []
    assert listed(w, "ana") == []
  end

  test "PN13 a proposal in an owned area enters and leaves once decided" do
    w = tray_of(world())

    id = propose(w, "Anchors are A4.")
    apply!(w)
    assert stored(w) == [decision: id]

    {:ok, %{results: [%{ok: true}]}} = approve(w, id)
    apply!(w)
    refute {:decision, id} in stored(w)
    refute {:decision, id} in listed(w, "ana")
  end

  test "PN13 an assigned work enters with its handoff covered, and leaves when closed" do
    w = tray_of(world())
    id = work(w, ["ana"])
    apply!(w)

    assert [%{type: :work, id: ^id, urgency: :blocks}] = items(w, "ana")

    {:ok, _} =
      Close.run(w.d, "pedro", %{request_id: req(), id: id, outcome: :rejected, reason: "Not now."})

    apply!(w)
    refute {:work, id} in stored(w)
    refute Enum.any?(items(w, "ana"), &(&1.type == :work))
  end

  test "PN13 gaps and documents enter and leave by their events" do
    w = tray_of(world())

    {:ok, %{gap_id: gap}} =
      ReportGap.run(w.d, "pedro", %{
        request_id: req(),
        question: "Which anchors resist salt?",
        suggested_area: @area
      })

    {:ok, %{document_id: document}} =
      Deposit.run(
        w.d,
        "pedro",
        %{request_id: req(), area: @area, title: "Minutes", text: "x", share_with: ["ana"]},
        %{key: "muse"}
      )

    apply!(w)
    assert stored(w) == [document: document, gap: gap]

    {:ok, _} = GetDocument.run(w.d, "ana", %{document_id: document}, @key)
    apply!(w)
    assert stored(w) == [gap: gap]
  end

  test "PN13 a change delivered twice leaves the same tray" do
    w = tray_of(world())
    handoff(w, "pedro", "ana")
    propose(w, "Anchors are A4.")
    work(w, ["ana"])
    apply!(w)
    once = full(w)

    # at-least-once: every event of the network again
    Env.update_net(w.d.scope, &%{&1 | applied: 0})
    assert apply!(w).changes > 0
    assert full(w) == once
    assert length(once) == length(Enum.uniq_by(once, &{&1.type, &1.id}))
  end

  test "PN16 a rebuild gives exactly what the events kept, after a mixed run of operations" do
    w = tray_of(world())

    a = propose(w, "Anchors are A4.")
    apply!(w)
    b = propose(w, "The membrane is breathable.")
    first = handoff(w, "pedro", "ana")
    w1 = work(w, ["ana"])
    apply!(w)
    {:ok, _} = approve(w, a)
    {:ok, _} = ack(w, "ana", first)
    apply!(w)
    mine = handoff(w, "ana", "pedro")

    {:ok, _} =
      Reply.run(w.d, "pedro", %{request_id: req(), handoff_id: mine, text: "Done."}, %{
        key: "muse",
        key_id: "k-muse"
      })

    apply!(w)
    Clock.advance_days(w.env, 1)

    {:ok, _} =
      ReportGap.run(w.d, "pedro", %{
        request_id: req(),
        question: "Which anchors resist salt?",
        suggested_area: @area
      })

    apply!(w)

    kept = full(w)
    assert Enum.map(kept, & &1.type) |> Enum.uniq() == [:decision, :gap, :handoff, :work]
    assert Enum.any?(kept, &(&1.id == b))
    assert Enum.any?(kept, &(&1.id == w1))

    assert {:ok, %{trays: 1}} = Rebuild.network(w.d)
    assert full(w) == kept
    assert :built = Rebuild.key(w.d, "k-claude")
    assert full(w) == kept
    assert :gone = Rebuild.key(w.d, "k-nobody")
  end

  test "PN16 without its tray a key is answered from the tables, and the tray is made again" do
    w = world()
    claim = propose(w, "Anchors are A4.")
    w = tray_of(w)

    :ok = TrayStore.delete(w.d.scope, "k-claude")
    assert listed(w, "ana") == [decision: claim]
    assert %{ready: false} = TrayStore.get(w.d.scope, "k-claude")

    apply!(w)
    assert stored(w) == [decision: claim]
  end

  test "PN14 a role revoked, with no event of the object, stops its items at once" do
    w = world()
    propose(w, "Anchors are A4.")
    w = tray_of(w)
    assert {:ok, %{totals: %{total: 1}}} = pending(w, "ana", %{summary: true})

    Env.update_net(w.d.scope, &put_in(&1.actors["ana"].roles, []))

    assert {:ok, %{totals: %{total: 0}}} = pending(w, "ana", %{summary: true})
    assert items(w, "ana") == []
    apply!(w)
    assert stored(w) == []
  end

  test "PN14 a delegation that ends, by the clock alone, stops the items of its area" do
    now = ~U[2026-12-10 10:00:00.000Z]

    areas =
      Enum.map(areas(), fn
        %{id: @area} = a ->
          delegation = %{
            to: "pedro",
            actions: ["approve"],
            until: DateTime.add(now, 3_600)
          }

          %{a | policy: %{a.policy | delegations: [delegation]}}

        a ->
          a
      end)

    w = world(areas: areas, now: now)
    claim = propose(w, "Anchors are A4.")
    w = tray_of(w, "pedro")
    assert listed(w, "pedro") == [decision: claim]
    assert stored(w) == [decision: claim]

    Clock.set(w.env, DateTime.add(now, 3_601))
    assert listed(w, "pedro") == []
  end

  test "PN14 an access grant that lapses stops the items of the area it opened" do
    now = ~U[2026-12-10 10:00:00.000Z]

    areas =
      Enum.map(areas(), fn
        %{id: @area} = a ->
          %{a | policy: %{a.policy | default_visibility: "role:site-manager"}}

        a ->
          a
      end)

    w = world(areas: areas, now: now)

    :ok =
      w.d.access_requests.save_grant(tx(w.d), %AccessGrant{
        id: "grant_1",
        area: @area,
        beneficiary: "pedro",
        level: :read,
        until: DateTime.add(now, 3_600),
        granted_by: "ana",
        granted_at: now,
        request: "areq_1"
      })

    id = handoff(w, "ana", "pedro")
    w = tray_of(w, "pedro")
    assert stored(w) == [handoff: id]

    Clock.set(w.env, DateTime.add(now, 3_601))
    assert {:ok, %{totals: %{total: 0}}} = pending(w, "pedro", %{summary: true})
    assert listed(w, "pedro") == []
    apply!(w)
    assert stored(w) == []
  end

  test "PN14 a handoff that ends and a claim that enters the warning change the tray by time alone" do
    w = world()
    now = w.d.clock.now(w.d.scope)
    id = handoff(w, "pedro", "ana")

    claim =
      active_claim(w,
        area: @area,
        text: "The sealant is polyurethane.",
        valid_until: DateTime.add(now, 30 * 86_400)
      )

    w = tray_of(w)
    assert stored(w) == [handoff: id]

    # inside the 14 days of warning: no event tells it
    Clock.advance_days(w.env, 17)
    assert {:expiring, claim} in listed(w, "ana")
    apply!(w)
    assert {:expiring, claim} in stored(w)

    Clock.advance_days(w.env, 30)
    refute {:handoff, id} in listed(w, "ana")
    assert {:ok, _} = ExpireHandoffs.run(w.d)
  end

  test "PN15 what closed and still waits in the tray is dropped from the page, never acted on" do
    w = world()
    claim = propose(w, "Anchors are A4.")
    other = propose(w, "The membrane is breathable.")
    w = tray_of(w)

    {:ok, %{results: [%{ok: true}]}} = approve(w, claim)
    # not applied yet: the tray still holds it
    assert {:decision, claim} in stored(w)

    assert {:ok, %{totals: %{total: 1}, groups: [%{total: 1, items: [%{id: ^other}]}]}} =
             pending(w, "ana")

    # deciding it again is the usual harmless error, and changes nothing
    events = event_types(w)
    assert {:ok, %{results: [%{ok: false, error: %{code: code}}]}} = approve(w, claim)
    assert code == :invalid_transition
    assert event_types(w) == events
  end

  test "PN15 an acknowledged or replaced handoff still in the tray does nothing" do
    w = world()
    first = handoff(w, "pedro", "ana")
    w = tray_of(w)

    second = handoff(w, "pedro", "ana", %{supersedes: first})
    assert {:handoff, first} in stored(w)
    events = event_types(w)
    assert {:error, %{code: code}} = ack(w, "ana", first)
    assert code == :conflict
    assert event_types(w) == events
    refute Enum.any?(items(w, "ana"), &(&1.id == first))
    assert second
  end

  test "PN15 a page is filled with what is still there" do
    w = world()
    claims = for n <- 1..5, do: propose(w, "Statement number #{n} about anchors.")
    w = tray_of(w)
    # the two that come first in the order: the page has to reach further
    {first, rest_of} = claims |> Enum.sort() |> Enum.split(2)

    {:ok, _} = Decide.run(w.d, "ana", %{request_id: req(), ids: first, action: :approve})

    assert {:ok, %{totals: %{total: 3}, groups: [%{items: shown}], next_cursor: cursor}} =
             pending(w, "ana", %{limit: 2})

    assert {:ok, %{groups: [%{items: rest}]} = last} =
             pending(w, "ana", %{limit: 2, cursor: cursor})

    refute Map.has_key?(last, :next_cursor)
    assert Enum.map(shown ++ rest, & &1.id) == rest_of
  end

  test "PN15 a tray whose changes wait too long is not served: the tables are read" do
    w = tray_of(world())
    id = handoff(w, "pedro", "ana")
    Clock.set(w.env, DateTime.add(w.d.clock.now(w.d.scope), 31))

    assert listed(w, "ana") == [handoff: id]
    assert stored(w) == []
  end

  test "PN17 a difference put in by hand is repaired by the periodic check, which tells it" do
    w = world()
    claim = propose(w, "Anchors are A4.")
    w = tray_of(w)

    tray = TrayStore.get(w.d.scope, "k-claude")
    :ok = TrayStore.put(w.d.scope, tray, [], :all)
    assert stored(w) == []

    handler = "drift-#{inspect(self())}"
    test = self()

    :telemetry.attach(
      handler,
      [:knowledge, :pending, :drift],
      fn _, measures, meta, _ -> send(test, {:drift, measures, meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    # checked just now: not before the interval
    assert {:ok, %{checked: 0}} = Verify.run(w.d)
    Clock.advance_days(w.env, 1)
    assert {:ok, %{checked: 1, repaired: 1}} = Verify.run(w.d)
    assert_received {:drift, %{missing: 1, extra: 0}, %{key_id: "k-claude"}}
    assert stored(w) == [decision: claim]

    Clock.advance_days(w.env, 1)
    assert {:ok, %{checked: 1, repaired: 0}} = Verify.run(w.d)
    refute_received {:drift, _, _}
  end

  test "PN18 summary of thousands of items is served from the tray, with the totals of a rebuild" do
    w = world()
    for n <- 1..3_000, do: :ok = w.d.gaps.save(tx(w.d), gap(n))
    w = tray_of(w)

    blind = %{
      w.d
      | claims: NoTables,
        gaps: NoTables,
        disputes: NoTables,
        handoffs: NoTables,
        work: NoTables,
        documents: NoTables,
        events: NoTables,
        skills: NoTables
    }

    assert {:ok, %{totals: %{total: 3_000, by_type: %{gap: 3_000}}} = summary} =
             Pending.run(blind, "ana", %{summary: true}, opts())

    assert {:ok, %{trays: 1}} = Rebuild.network(w.d)
    assert {:ok, ^summary} = Pending.run(blind, "ana", %{summary: true}, opts())
    assert length(stored(w)) == 3_000
  end

  # what waits for `actor` is the same from the tray as from the tables, and it is nothing
  defp nothing_left!(w, actor) do
    assert {:ok, direct} =
             Pending.run(%{w.d | trays: nil}, actor, %{summary: true}, opts())

    assert direct.totals.total == 0
    assert {:ok, %{totals: %{total: 0}}} = pending(w, actor, %{summary: true})
  end

  defp deposit(w, extra) do
    cmd = Map.merge(%{request_id: req(), area: @area, title: "Minutes", text: "x"}, extra)
    {:ok, r} = Deposit.run(w.d, "ana", cmd, %{key: "muse"})
    r.document_id
  end

  test "PN14 a share of a document that lapses stops counting it, with no event" do
    w = world()
    now = w.d.clock.now(w.d.scope)
    document = deposit(w, %{share_with: ["pedro"], share_until: DateTime.add(now, 3_600)})
    w = tray_of(w, "pedro")
    assert stored(w) == [document: document]

    Clock.set(w.env, DateTime.add(now, 3_601))
    nothing_left!(w, "pedro")
  end

  test "PN14 the share of a document a handoff is about lapses: the handoff is not counted" do
    w = world(areas: restricted_areas())
    now = w.d.clock.now(w.d.scope)
    document = deposit(w, %{share_with: ["pedro"], share_until: DateTime.add(now, 3_600)})
    id = handoff(w, "ana", "pedro", %{area: nil, document_id: document})
    {:ok, _} = GetDocument.run(w.d, "pedro", %{document_id: document}, @key)
    w = tray_of(w, "pedro")
    assert stored(w) == [handoff: id]

    Clock.set(w.env, DateTime.add(now, 3_601))
    nothing_left!(w, "pedro")
  end

  test "PN14 a delegation to share that ends hides what only it showed" do
    now = ~U[2026-12-10 10:00:00.000Z]

    areas =
      Enum.map(areas(), fn
        %{id: @area} = a ->
          delegation = %{to: "pedro", actions: ["share"], until: DateTime.add(now, 3_600)}
          %{a | policy: %{a.policy | delegations: [delegation]}}

        a ->
          a
      end)

    w = world(areas: areas, now: now)
    # restricted to somebody else: pedro reads it only as who may share in the area
    document = deposit(w, %{share_with: ["marta"]})
    id = handoff(w, "ana", "pedro", %{area: nil, document_id: document})
    w = tray_of(w, "pedro")
    assert stored(w) == [handoff: id]

    Clock.set(w.env, DateTime.add(now, 3_601))
    nothing_left!(w, "pedro")
  end

  test "PN14 a handoff whose claim moves out of sight leaves the tray" do
    w = world(areas: areas() ++ [secret_area()])
    claim = active_claim(w, area: "projects", text: "Anchors are A4.")
    id = handoff(w, "marta", "pedro", %{area: nil, claim_id: claim})
    w = tray_of(w, "pedro")
    assert stored(w) == [handoff: id]

    {:ok, %{status: :moved}} =
      MoveClaim.run(w.d, "marta", %{request_id: req(), id: claim, area: "secret", reason: "x"})

    apply!(w)
    assert stored(w) == []
    nothing_left!(w, "pedro")
  end

  test "PN14 a handoff whose document is unshared leaves the tray" do
    w = world(areas: restricted_areas())
    document = deposit(w, %{share_with: ["pedro"]})
    id = handoff(w, "ana", "pedro", %{area: nil, document_id: document})
    {:ok, _} = GetDocument.run(w.d, "pedro", %{document_id: document}, @key)
    w = tray_of(w, "pedro")
    assert stored(w) == [handoff: id]

    {:ok, _} =
      ShareDocument.run(w.d, "ana", %{
        request_id: req(),
        document_id: document,
        unshare: ["pedro"]
      })

    apply!(w)
    assert stored(w) == []
    nothing_left!(w, "pedro")
  end

  test "PN14 a handoff whose gap is given to an area out of sight leaves the tray" do
    w = world(areas: areas() ++ [secret_area()])

    {:ok, %{gap_id: gap}} =
      ReportGap.run(w.d, "pedro", %{request_id: req(), question: "Which tide opens it?"})

    id = handoff(w, "marta", "pedro", %{area: nil, gap_id: gap})
    w = tray_of(w, "pedro")
    assert stored(w) == [handoff: id]

    {:ok, %{results: [%{ok: true}]}} =
      UpdateGap.run(w.d, "marta", %{ids: [gap], action: :assign, area: "secret"})

    apply!(w)
    assert stored(w) == []
    nothing_left!(w, "pedro")
  end

  test "PN14 an area whose default audience changes hides what the tray counted" do
    now = ~U[2026-12-10 10:00:00.000Z]
    w = world(areas: restricted_areas(), now: now)

    :ok =
      w.d.access_requests.save_grant(tx(w.d), %AccessGrant{
        id: "grant_1",
        area: @area,
        beneficiary: "pedro",
        level: :read,
        until: nil,
        granted_by: "ana",
        granted_at: now,
        request: "areq_1"
      })

    claim = "claim_kept"
    kept = Helpers.claim(claim, area: @area, visibility: "role:site-manager")
    :ok = w.d.claims.save(tx(w.d), kept)
    id = handoff(w, "ana", "pedro", %{area: nil, claim_id: claim})
    w = tray_of(w, "pedro")
    assert stored(w) == [handoff: id]

    # pedro still reads the area by the grant, but no longer what kept the old audience
    Env.update_net(w.d.scope, fn net ->
      update_in(net.areas[@area].policy, &%{&1 | default_visibility: "role:partner"})
    end)

    nothing_left!(w, "pedro")
  end

  defp restricted_areas do
    Enum.map(areas(), fn
      %{id: @area} = a -> %{a | policy: %{a.policy | default_visibility: "role:site-manager"}}
      a -> a
    end)
  end

  defp secret_area,
    do: %Area{
      id: "secret",
      owner: "role:partner",
      policy: policy(level: :open, default_visibility: "role:partner")
    }

  test "PN16 the tray of an actor that left is removed" do
    w = tray_of(world())
    Env.update_net(w.d.scope, &%{&1 | actors: Map.delete(&1.actors, "ana")})
    handoff(w, "pedro", "marta", %{area: "projects"})
    apply!(w)
    assert TrayStore.get(w.d.scope, "k-claude") == nil
  end

  defp gap(n), do: %Gap{id: "gap_#{n}", question: "Question #{n}?", area: @area, state: :open}
end
