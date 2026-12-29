defmodule Tejente.Knowledge.PendingWorkReadsTest do
  # PF5: the works the handoffs are about are read at once, and the count is of what `pending` tells.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Contracts.Helpers,
    only: [claim: 2, dependency: 2, document: 2, gap: 2, handoff: 2, work: 2]

  import Tejente.Knowledge.Test.Fixture, except: [claim: 2]

  alias Tejente.Knowledge.Handoffs.Application.Inbox
  alias Tejente.Knowledge.Pending.Application.{Pending, PendingHandoffs, Query, Sources}
  alias Tejente.Knowledge.Pending.Application.Sources.Handoff
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Test.CountingWorkStore
  alias Tejente.Knowledge.Work.Domain.Work

  @opts %{key: "claude", key_id: "k-other"}
  @all Enum.map(Sources.all(), & &1.permission())

  defp save(w, store, items) do
    w.d.uow.in_area(w.d.scope, "regulations", fn tx ->
      for item <- items, do: :ok = Map.fetch!(w.d, store).save(tx, item)
    end)
  end

  defp counting(w), do: %{w | d: %{w.d | work: CountingWorkStore}}

  defp ago(w, seconds), do: DateTime.add(Context.now(w.d), -seconds)
  defp ahead(w, seconds), do: DateTime.add(Context.now(w.d), seconds)

  defp told(w, id, anchor, seconds_ago) do
    at = ago(w, seconds_ago)

    message = %{
      by: "marta",
      key: "muse",
      key_id: "k-muse",
      text: Work.assignment_opening() <> id,
      from_sender?: true,
      at: at
    }

    handoff(id,
      anchor: anchor,
      area: "projects",
      created_at: at,
      expires_at: ahead(w, 864_000),
      messages: [message]
    )
  end

  defp assigned(w, id, fields) do
    assignee = %{id: "ana", at: ago(w, 7200), by: "marta"}
    work(id, [area: "projects", assignees: [assignee]] ++ fields)
  end

  # held by another key of ana for an hour: its assignment waits for that key, not for this one
  defp held(w),
    do: %{
      actor_id: "ana",
      key: "other",
      key_id: "k-held",
      offered: false,
      at: ago(w, 60),
      expires_at: ahead(w, 3600)
    }

  # `n` handoffs that assign ana a work, every other one held by another key
  defp world(n) do
    w = Tejente.Knowledge.Test.Fixture.setup()

    works =
      for i <- 1..n,
          do: assigned(w, "work_#{i}", if(rem(i, 2) == 1, do: [claim: held(w)], else: []))

    save(w, :work, works)

    handoffs =
      for i <- 1..n, do: told(w, "handoff_#{i}", %{type: :work, id: "work_#{i}"}, 3600 - i)

    save(w, :handoffs, handoffs)
    counting(w)
  end

  defp query(w, actor) do
    %Query{
      actor: Context.resolve!(w.d, actor),
      key: %{id: "k-other", name: "claude"},
      areas: ~w(regulations projects building-solutions),
      now: Context.now(w.d),
      permissions: @all
    }
  end

  defp reads(fun) do
    CountingWorkStore.reset()
    result = fun.()
    {result, length(CountingWorkStore.reads())}
  end

  defp inbox(w, cmd) do
    {:ok, page} = Inbox.run(w.d, "ana", cmd, @opts)
    page
  end

  test "PF5 the items of the source read the works once, with 2 handoffs as with 20" do
    for n <- [2, 20] do
      w = world(n)
      {items, count} = reads(fn -> Handoff.items(w.d, query(w, "ana"), :all) end)
      assert length(items) == div(n, 2)
      assert count == 1

      ids = for i <- 1..n, do: %{id: "handoff_#{i}", covers: []}
      {^items, count} = reads(fn -> Handoff.items(w.d, query(w, "ana"), ids) end)
      assert count == 1
    end
  end

  test "PF5 the next change reads the works once, and is the end of the lease" do
    for n <- [2, 20] do
      w = world(n)
      {next, count} = reads(fn -> Handoff.next_change(w.d, query(w, "ana")) end)
      assert next == ahead(w, 3600)
      assert count == 1
    end
  end

  test "PF5 HO4 the inbox reads the works once, only those of the handoffs it shows" do
    for n <- [2, 20] do
      w = world(n)
      {page, count} = reads(fn -> inbox(w, %{limit: 100}) end)
      assert length(page.handoffs) == n
      assert Enum.all?(page.handoffs, & &1.anchor_visible)
      assert count == 1
      {_, count} = reads(fn -> inbox(w, %{limit: 100, pending_only: true}) end)
      assert count == 1
    end

    w = world(20)
    {page, 1} = reads(fn -> inbox(w, %{limit: 2}) end)
    assert page.total == 20
    assert CountingWorkStore.reads() == [Enum.map(page.handoffs, & &1.anchor.id)]
  end

  test "PF5 pending reads works as many times with 2 handoffs as with 20" do
    counts =
      for n <- [2, 20] do
        w = world(n)

        {{:ok, _}, count} =
          reads(fn -> Pending.run(w.d, "ana", %{}, Map.put(@opts, :permissions, @all)) end)

        count
      end

    assert [same, same] = counts
  end

  # One handoff about each kind of thing, and one about each thing that can happen to a work.
  defp every_anchor do
    hidden = %Tejente.Knowledge.Shared.Domain.Area{
      id: "board",
      owner: "role:partner",
      policy: policy(level: :open, default_visibility: "role:partner")
    }

    w = Tejente.Knowledge.Test.Fixture.setup(areas: areas() ++ [hidden])

    version = %{number: 1, by: "marta", key: "muse", key_id: "k-muse", at: ago(w, 9000)}
    save(w, :claims, [claim("claim_1", area: "projects")])
    save(w, :documents, [document("document_1", area: "projects", versions: [version])])
    save(w, :gaps, [gap("gap_1", area: "projects")])

    save(w, :work, [
      work("work_seen", area: "projects"),
      work("work_hidden", area: "board"),
      assigned(w, "work_held", claim: held(w)),
      assigned(w, "work_waiting", claim: held(w)),
      work("work_before", area: "projects")
    ])

    save(w, :dependencies, [dependency("work_waiting", "work_before")])

    anchors = [
      area: "projects",
      claim: "claim_1",
      document: "document_1",
      gap: "gap_1",
      work: "work_seen",
      work: "work_hidden",
      work: "work_gone",
      work: "work_held",
      work: "work_waiting"
    ]

    handoffs =
      for {{type, id}, i} <- Enum.with_index(anchors),
          do: told(w, "handoff_#{id}", %{type: type, id: id}, 3600 - i)

    save(w, :handoffs, handoffs)
    w
  end

  test "PF5 HO4 WK21 WK34 about every kind of anchor each key is told the same" do
    w = every_anchor()

    items = Handoff.items(w.d, query(w, "ana"), :all)

    assert Enum.sort(Enum.map(items, &{&1.id, &1.area})) ==
             Enum.sort([
               {"handoff_projects", "projects"},
               {"handoff_claim_1", "projects"},
               {"handoff_document_1", "projects"},
               {"handoff_gap_1", "projects"},
               {"handoff_work_seen", "projects"},
               {"handoff_work_waiting", "projects"}
             ])

    assert Handoff.next_change(w.d, query(w, "ana")) == ahead(w, 3600)

    page = inbox(w, %{limit: 100})

    assert Enum.map(page.handoffs, &{&1.handoff_id, &1.anchor_visible}) == [
             {"handoff_work_waiting", true},
             {"handoff_work_held", true},
             {"handoff_work_gone", false},
             {"handoff_work_hidden", false},
             {"handoff_work_seen", true},
             {"handoff_gap_1", true},
             {"handoff_document_1", true},
             {"handoff_claim_1", true},
             {"handoff_projects", true}
           ]

    assert {:ok, %{pending: 6}} = PendingHandoffs.run(w.d, "ana", %{}, @opts)
  end

  test "HO8 the count is of the handoffs pending tells of, as an item or inside another one" do
    # `world/1`: the assignment of a work ana can take is told by the item of the work
    assert {["handoff_2", "handoff_4"], []} = {told_inside(world(4)), told_alone(world(4))}

    for w <- [every_anchor(), world(4)] do
      told = Enum.uniq(told_alone(w) ++ told_inside(w))
      assert {:ok, %{pending: pending}} = PendingHandoffs.run(w.d, "ana", %{}, @opts)
      assert pending == length(told)
    end

    assert Enum.sort(told_alone(every_anchor())) ==
             ~w(handoff_claim_1 handoff_document_1 handoff_gap_1 handoff_projects handoff_work_seen
                handoff_work_waiting)
  end

  defp told_alone(w) do
    opts = Map.put(@opts, :permissions, @all)
    {:ok, %{groups: groups}} = Pending.run(w.d, "ana", %{limit: 100}, opts)
    for %{type: :handoff, items: items} <- groups, %{id: id} <- items, do: id
  end

  defp told_inside(w) do
    for source <- Sources.all(),
        item <- source.items(w.d, query(w, "ana"), :all),
        {:handoff, id} <- item.covers,
        do: id
  end

  test "PF5 HO8 the count reads the works once, with 2 handoffs as with 20" do
    for n <- [2, 20] do
      w = world(n)

      {{:ok, %{pending: pending}}, count} =
        reads(fn -> PendingHandoffs.run(w.d, "ana", %{}, @opts) end)

      assert pending == div(n, 2)
      assert count == 1
    end
  end
end
