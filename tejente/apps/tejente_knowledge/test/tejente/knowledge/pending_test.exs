defmodule Tejente.Knowledge.PendingTest do
  # PN1–PN10: the `pending` use case over in-memory adapters.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Cases.Application.{Cancel, Resume, Start}
  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Documents.Application.{Deposit, GetDocument}
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, Reply, Send}
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, PendingSource, Sources}
  alias Tejente.Knowledge.Pending.Application.Trays
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Shared.Application.ReviewQueue
  alias Tejente.Knowledge.Test.InMemory.{Env, TrayStore}
  alias Tejente.Knowledge.Work.Application.{Close, Create}
  alias Tejente.Knowledge.Workflows.Application.Propose, as: ProposeWorkflow

  @area "building-solutions"
  @key %{key: "claude", key_id: "k-claude"}
  @all Enum.map(Sources.all(), & &1.permission())

  defp pending(w, actor, cmd \\ %{}, opts \\ %{}) do
    opts = Map.merge(Map.put(@key, :permissions, @all), opts)
    Pending.run(w.d, actor, cmd, opts)
  end

  defp items(w, actor, cmd \\ %{}, opts \\ %{}) do
    {:ok, %{groups: groups}} = pending(w, actor, cmd, opts)
    Enum.flat_map(groups, & &1.items)
  end

  defp types(w, actor), do: w |> items(actor) |> Enum.map(& &1.type) |> Enum.sort()

  defp propose(w, text, extra \\ []) do
    {by, extra} = Keyword.pop(extra, :by, "pedro")
    {:ok, r} = Propose.run(w.d, by, cmd(Keyword.merge([area: @area, text: text], extra)))

    r.claim_id
  end

  defp handoff(w, from, to, extra \\ %{}) do
    cmd =
      Map.merge(%{request_id: req(), to: to, area: @area, text: "Please look at zone B."}, extra)

    {:ok, sent} = Send.run(w.d, from, cmd, %{key: "muse", key_id: "k-muse"})
    sent.handoff_id
  end

  defp work(w, assignees, by \\ "pedro") do
    {:ok, r} =
      Create.run(
        w.d,
        by,
        %{request_id: req(), area: @area, title: "Check the anchors", assignees: assignees},
        %{key: "muse", key_id: "k-muse"}
      )

    r.work_id
  end

  defp document(w) do
    {:ok, r} =
      Deposit.run(
        w.d,
        "pedro",
        %{request_id: req(), area: @area, title: "Minutes", text: "x", share_with: ["ana"]},
        %{key: "muse"}
      )

    r.document_id
  end

  # one pending thing of each kind for ana, the owner of building-solutions
  defp scenario do
    w = setup()
    claim = propose(w, "Facades of zone B use 8 cm of wool.")
    handoff = handoff(w, "pedro", "ana")

    {:ok, %{gap_id: gap}} =
      ReportGap.run(w.d, "pedro", %{
        request_id: req(),
        question: "Which anchors resist salt?",
        suggested_area: @area
      })

    work = work(w, ["ana"])
    document = document(w)
    ids = %{claim: claim, handoff: handoff, gap: gap, work: work, document: document}
    {w, ids}
  end

  test "PN1 lists one of each grouped, with totals, age and the call that closes it" do
    {w, ids} = scenario()
    assert {:ok, %{totals: totals, groups: groups} = result} = pending(w, "ana")

    assert totals.total == 5

    assert totals.by_type == %{
             decision: 1,
             handoff: 1,
             gap: 1,
             work: 1,
             document: 1,
             expiring: 0,
             skill_update: 0,
             access: 0,
             pointer: 0,
             workflow: 0,
             case: 0,
             form: 0
           }

    refute Map.has_key?(result, :next_cursor)

    by_type = Map.new(Enum.flat_map(groups, & &1.items), &{&1.type, &1})

    for {type, id} <- [decision: ids.claim, handoff: ids.handoff, gap: ids.gap] do
      assert %{id: ^id, area: @area, age_seconds: age, summary: summary} = by_type[type]
      assert age >= 0 and summary != ""
    end

    assert %{tool: "decide", action: "approve", arguments: %{"ids" => [claim]}} =
             by_type.decision.closes_with

    assert claim == ids.claim
    assert %{tool: "handoff", action: "ack", arguments: handoff} = by_type.handoff.closes_with
    assert handoff["handoffId"] == ids.handoff
    assert %{tool: "decide", action: "close_gap"} = by_type.gap.closes_with
    # the assignment handoff is the same matter: the work blocks and is closed by taking it
    assert %{id: work, urgency: :blocks, closes_with: %{tool: "handoff"}} = by_type.work
    assert work == ids.work
    assert %{tool: "custody", action: "get"} = by_type.document.closes_with
  end

  test "PN2 changes nothing and emits no event" do
    {w, _} = scenario()
    before = db(w)
    {:ok, _} = pending(w, "ana")
    {:ok, _} = pending(w, "ana", %{summary: true})
    assert db(w) == before
  end

  test "PN1 what was acknowledged, decided and downloaded is no longer listed" do
    {w, ids} = scenario()

    {:ok, _} =
      Acknowledge.run(w.d, "ana", %{request_id: req(), handoff_id: ids.handoff}, @key)

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "ana", %{request_id: req(), ids: [ids.claim], action: :approve})

    {:ok, _} = GetDocument.run(w.d, "ana", %{document_id: ids.document}, @key)

    assert types(w, "ana") == [:gap, :work]
  end

  test "PN6 a work and its assignment handoff are one; another handoff about it is its own" do
    w = setup()
    id = work(w, ["ana"])
    other = handoff(w, "luis", "ana", %{area: nil, work_id: id})

    assert [%{type: :work, id: ^id}, %{type: :handoff, id: ^other}] =
             items(w, "ana") |> Enum.sort_by(& &1.type, :desc)

    assert {:ok, %{totals: %{total: 2}}} = pending(w, "ana")

    # a key that may not read handoffs is told of the work and of no handoff
    assert [%{type: :work, urgency: :normal, closes_with: %{tool: "work"}}] =
             items(w, "ana", %{}, %{permissions: ["knowledge.work.read"]})
  end

  test "PN6 the work covers only its assignment handoff: a later one of the same sender stays" do
    w = setup()
    id = work(w, ["ana"])
    later = handoff(w, "pedro", "ana", %{area: nil, work_id: id, text: "Change of plan."})

    assert [%{type: :handoff, id: ^later}, %{type: :work, id: ^id, closes_with: closes}] =
             items(w, "ana") |> Enum.sort_by(& &1.type)

    assert {:ok, %{totals: %{total: 2}}} = pending(w, "ana")

    # once the assignment is taken, the later one is still there and the work no longer blocks
    %{arguments: %{"handoffId" => assignment}} = closes
    assert assignment != later
    {:ok, _} = Acknowledge.run(w.d, "ana", %{request_id: req(), handoff_id: assignment}, @key)

    assert [%{type: :handoff, id: ^later}, %{type: :work, urgency: :normal}] =
             items(w, "ana") |> Enum.sort_by(& &1.type)
  end

  test "PN1 a reply to what the actor sent waits for it; what it sent and nobody answered does not" do
    w = setup()
    id = handoff(w, "ana", "pedro")
    assert items(w, "ana") == []
    assert [%{type: :handoff, summary: "From ana: " <> _}] = items(w, "pedro")

    {:ok, _} =
      Reply.run(w.d, "pedro", %{request_id: req(), handoff_id: id, text: "Done on Friday."}, %{
        key: "muse",
        key_id: "k-muse"
      })

    assert [%{type: :handoff, id: ^id, urgency: :blocks} = reply] = items(w, "ana")
    assert reply.summary == "Reply from pedro to your handoff: Done on Friday."
    assert %{tool: "handoff", action: "ack"} = reply.closes_with
    # the one who replied waits for nothing
    assert items(w, "pedro") == []

    {:ok, _} = Acknowledge.run(w.d, "ana", %{request_id: req(), handoff_id: id}, @key)
    assert items(w, "ana") == []
  end

  test "PN7 nothing of an area the actor does not see is listed or counted" do
    areas =
      Enum.map(areas(), fn
        %{id: @area} = a -> %{a | policy: %{a.policy | default_visibility: "role:site-manager"}}
        a -> a
      end)

    w = Tejente.Knowledge.Test.Fixture.setup(areas: areas)
    propose(w, "Anchors are A4.", by: "ana")
    work(w, ["ana"], "ana")

    # marta does not see the area: not its items, not its totals, and no filter tells it is there
    assert items(w, "marta") == []
    assert {:ok, %{totals: %{total: 0}}} = pending(w, "marta")

    hidden = pending(w, "marta", %{area: @area})
    missing = pending(w, "marta", %{area: "never-there"})
    assert {:error, %{code: :area_not_found, message: message}} = hidden
    assert {:error, %{code: :area_not_found, message: other}} = missing
    assert String.replace(message, @area, "never-there") == other
  end

  test "PN1 an agent decides nothing without a delegation" do
    w = setup()
    propose(w, "Anchors are A4.")
    assert [%{type: :decision}] = items(w, "ana")
    assert items(w, "agent:minutes") == []
  end

  test "PN3 PN4 order, filters and the expiring claims" do
    {w, ids} = scenario()

    claim =
      active_claim(w,
        area: @area,
        text: "The sealant is polyurethane.",
        valid_until: DateTime.add(w.d.clock.now(w.d.scope), 86_400)
      )

    listed = items(w, "ana")

    assert Enum.map(listed, & &1.urgency) == [
             :blocks,
             :blocks,
             :blocks,
             :expires,
             :normal,
             :normal
           ]

    assert %{type: :expiring, id: ^claim, closes_with: %{action: "renew"}} = Enum.at(listed, 3)

    assert {:ok, %{totals: %{total: 1, by_type: %{gap: 1} = by_type}}} =
             pending(w, "ana", %{types: [:gap]})

    assert Map.keys(by_type) == [:gap]
    assert [%{id: gap}] = items(w, "ana", %{types: [:gap]})
    assert gap == ids.gap
    assert length(items(w, "ana", %{area: @area})) == 6

    assert {:error, %{code: :invalid_input, message: "types takes " <> _}} =
             pending(w, "ana", %{types: [:nope]})

    assert {:error, %{code: :invalid_input, message: "limit" <> _}} =
             pending(w, "ana", %{limit: 101})

    assert {:error, %{code: :invalid_cursor}} = pending(w, "ana", %{cursor: "junk"})
  end

  test "PG1 PG2 pending takes up to 100, 20 by default, and walks them all" do
    w = setup()
    ids = for _ <- 1..101, do: work(w, ["ana"])

    assert length(items(w, "ana", %{types: [:work]})) == 20

    assert {:ok, %{totals: %{total: 101}, groups: groups, next_cursor: cursor}} =
             pending(w, "ana", %{types: [:work], limit: 100})

    first = Enum.flat_map(groups, & &1.items)
    assert length(first) == 100

    assert {:ok, last} = pending(w, "ana", %{types: [:work], limit: 100, cursor: cursor})
    refute Map.has_key?(last, :next_cursor)
    rest = Enum.flat_map(last.groups, & &1.items)
    assert Enum.sort(Enum.map(first ++ rest, & &1.id)) == Enum.sort(ids)

    for bad <- [0, 101] do
      assert {:error, %{code: :invalid_input, message: "limit must be between 1 and 100"}} =
               pending(w, "ana", %{limit: bad})
    end
  end

  test "PN1 a duplicate dispute does not offer to archive, which decide refuses" do
    w = setup()
    text = "The sealant is polyurethane."
    claim = active_claim(w, area: @area, text: text)
    other = active_claim(w, area: @area, text: "Sealant: polyurethane.")

    for {type, extra} <- [duplicate: %{against: other}, doubtful: %{}] do
      cmd = Map.merge(%{request_id: req(), id: claim, type: type, reason: "Same."}, extra)
      {:ok, %{dispute_id: dispute}} = Dispute.run(w.d, "pedro", cmd)

      assert %{closes_with: %{action: "approve", other_actions: others}} =
               Enum.find(items(w, "ana"), &(&1.id == dispute))

      assert others == if(type == :duplicate, do: [], else: ["archive"])

      {:ok, %{results: [%{ok: true}]}} =
        Decide.run(w.d, "ana", %{request_id: req(), ids: [dispute], action: :approve})
    end
  end

  test "PN8 proposals that decide takes together say so; a change does not" do
    w = setup()
    wool = active_claim(w, area: @area, text: "Zone B uses 8 cm of wool.")
    a = propose(w, "Anchors are stainless steel A4.")
    b = propose(w, "The membrane is breathable.")
    change = propose(w, "Zone B uses 12 cm.", type: :change, about: wool)

    closes = Map.new(items(w, "ana"), &{&1.id, &1.closes_with})

    assert %{batch: true, batch_ids: batch} = closes[a]
    assert Enum.sort(batch) == Enum.sort([a, b])
    assert closes[b].batch_ids == batch
    refute Map.has_key?(closes[change], :batch)

    # the batch it names is one decide takes, and pending did not run it
    assert claim(w, a).state == :proposed

    assert {:ok, %{results: [%{ok: true}, %{ok: true}]}} =
             Decide.run(w.d, "ana", %{request_id: req(), ids: batch, action: :approve})
  end

  test "PN9 each source needs the permission of what it lists" do
    {w, _} = scenario()

    assert {:ok, %{totals: totals}} =
             pending(w, "ana", %{}, %{permissions: ["knowledge.work.read"]})

    assert totals.by_type == %{form: 0, work: 1}
    assert {:ok, %{totals: %{total: 0}, groups: []}} = pending(w, "ana", %{}, %{permissions: []})
  end

  # ── stuck cases (PN26) ──────────────────────────────────────────────────────

  # two cases of `projects` (owner marta): one closed without advancing and one stalled
  defp stuck_cases(w) do
    {:ok, created} =
      ProposeWorkflow.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "Proposals",
        phases: [
          %{
            name: "Draft",
            responsible: %{person: "pedro"},
            closes: "c",
            work_title: "Draft {case}",
            next: "Review"
          },
          %{name: "Review", responsible: %{person: "luis"}, closes: "c", work_title: "Check"}
        ]
      })

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [created.version_id], action: :approve})

    start = fn name ->
      {:ok, started} = Start.run(w.d, "pedro", %{request_id: req(), area: "projects", name: name})
      started
    end

    {stopped, stalled} = {start.("Acme"), start.("Globex")}
    luis = Env.net(w.d.scope).actors["luis"]
    Env.update_net(w.d.scope, fn net -> update_in(net.actors, &Map.delete(&1, "luis")) end)
    close_work(w, stalled.work_id, :done)
    close_work(w, stopped.work_id, :rejected)
    {stopped, stalled, luis}
  end

  defp close_work(w, id, outcome) do
    {:ok, _} =
      Close.run(
        w.d,
        "pedro",
        %{request_id: req(), id: id, outcome: outcome, reason: "Ready."},
        %{key: "muse", key_id: "k-muse"}
      )
  end

  defp case_items(w, actor, opts \\ %{}),
    do: items(w, actor, %{types: [:case]}, opts) |> Enum.map(& &1.id) |> Enum.sort()

  test "PN26 each stuck case is one item for who decides in the area, and for nobody else" do
    w = setup()
    {stopped, stalled, _} = stuck_cases(w)
    both = Enum.sort([stopped.case_id, stalled.case_id])

    assert case_items(w, "marta") == both
    for who <- ~w(pedro ana eva), do: assert(case_items(w, who) == [])

    assert [
             %{urgency: :blocks, area: "projects", since: %DateTime{}, summary: summary} = item
             | _
           ] =
             items(w, "marta", %{types: [:case]})

    assert summary =~ ~r/Acme|Globex/

    assert %{
             tool: "workflow",
             action: "case-resume",
             arguments: %{"action" => "case-resume", "id" => id},
             needs: ["requestId"],
             other_actions: ["case-cancel"]
           } = item.closes_with

    assert id == item.id

    # a key that cannot read works is not told of cases (as `case-get`)
    assert case_items(w, "marta", %{permissions: ["knowledge.workflow.read"]}) == []

    Env.update_net(w.d.scope, fn net ->
      delegate = %{to: "ana", actions: ["approve"]}
      update_in(net.areas["projects"].policy.delegations, &[delegate | &1])
    end)

    assert case_items(w, "ana") == both
  end

  test "PN26 the item leaves when resumed or cancelled and stays while nobody can do it" do
    w = setup()
    w = %{w | d: %{w.d | trays: TrayStore}}
    opts = Map.put(@key, :permissions, @all)
    {:ok, _} = Pending.run(w.d, "marta", %{}, opts)
    {:ok, _} = ApplyChanges.run(w.d)
    {stopped, stalled, luis} = stuck_cases(w)
    {:ok, _} = ApplyChanges.run(w.d)

    stored = fn ->
      for %{type: :case, id: id} <- TrayStore.items(w.d.scope, "k-claude"), do: id
    end

    assert Enum.sort(stored.()) == Enum.sort([stopped.case_id, stalled.case_id])

    resume = fn id -> Resume.run(w.d, "marta", %{request_id: req(), id: id}, @key) end
    assert {:error, %{code: :responsible_unavailable}} = resume.(stalled.case_id)
    assert {:ok, _} = resume.(stopped.case_id)
    {:ok, _} = ApplyChanges.run(w.d)
    assert stored.() == [stalled.case_id]
    assert case_items(w, "marta") == [stalled.case_id]

    Env.update_net(w.d.scope, fn net -> put_in(net.actors["luis"], luis) end)
    assert case_items(w, "marta") == [stalled.case_id]

    {:ok, _} =
      Cancel.run(w.d, "marta", %{request_id: req(), id: stalled.case_id, reason: "Stop."})

    {:ok, _} = ApplyChanges.run(w.d)
    assert stored.() == []
    assert case_items(w, "marta") == []
  end

  test "PN26 a stuck case of an area being retired is not listed: neither call would work" do
    w = setup()
    w = %{w | d: %{w.d | trays: TrayStore}}
    opts = Map.put(@key, :permissions, @all)
    {stopped, stalled, _} = stuck_cases(w)
    {:ok, _} = Pending.run(w.d, "marta", %{}, opts)
    {:ok, _} = ApplyChanges.run(w.d)
    assert case_items(w, "marta") == Enum.sort([stopped.case_id, stalled.case_id])

    Env.update_net(w.d.scope, fn net -> put_in(net.areas["projects"].status, :retiring) end)

    refused = %{request_id: req(), id: stopped.case_id}
    assert {:error, %{code: :area_retiring}} = Resume.run(w.d, "marta", refused, @key)

    assert {:error, %{code: :area_retiring}} =
             Cancel.run(w.d, "marta", Map.put(refused, :reason, "Stop."))

    # the tray built before is not served, and the one built again holds none
    assert case_items(w, "marta") == []
    assert {:ok, %{totals: %{by_type: %{case: 0}}}} = pending(w, "marta", %{summary: true})
    {:ok, _} = ApplyChanges.run(w.d)
    assert [] == for(%{type: :case} = i <- TrayStore.items(w.d.scope, "k-claude"), do: i)
    assert case_items(w, "marta") == []
  end

  test "PN26 a tray built before the upgrade lists the stuck cases" do
    w = setup()
    w = %{w | d: %{w.d | trays: TrayStore}}
    opts = Map.put(@key, :permissions, @all)
    {stopped, stalled, _} = stuck_cases(w)
    {:ok, _} = Pending.run(w.d, "marta", %{}, opts)
    {:ok, _} = ApplyChanges.run(w.d)

    # as an earlier release left it: no `case` item and the fingerprint it computed
    q = Trays.query(w.d, "marta", opts)
    tray = TrayStore.get(w.d.scope, "k-claude")

    :ok =
      TrayStore.put(
        w.d.scope,
        %{tray | fingerprint: earlier_fingerprint(w.d, q)},
        [],
        [:case]
      )

    assert case_items(w, "marta") == Enum.sort([stopped.case_id, stalled.case_id])
  end

  # `Trays.fingerprint/2` as it was before SPRINT-064
  defp earlier_fingerprint(d, q) do
    areas = d.areas.tree(d.scope, nil)

    data = {
      q.actor.id,
      q.actor.kind,
      Enum.sort(q.actor.roles),
      Trays.profile(d, q),
      Enum.sort(q.areas),
      for(
        action <- ~w(approve close_gap renew share),
        do: Enum.sort(ReviewQueue.may(d, q.actor, areas, action))
      ),
      Enum.sort(for a <- areas, a.id in q.areas, do: {a.id, a.policy.default_visibility}),
      d.config.expiry_warning,
      d.config.pointer_freshness_days
    }

    :sha256 |> :crypto.hash(:erlang.term_to_binary(data, [:deterministic])) |> Base.encode16()
  end

  defmodule Extra do
    @behaviour PendingSource
    def type, do: :extra
    def permission, do: "x.read"
    def events, do: []

    def items(_d, q, _only),
      do: [%Item{type: :extra, id: "e1", since: q.now, urgency: :normal}]

    def present(_d, _q, items), do: Enum.map(items, &%{&1 | summary: "extra"})
  end

  test "PN10 a source is added by registering it" do
    w = setup()

    assert [%{type: :extra, summary: "extra"}] =
             items(w, "ana", %{}, %{sources: [Extra], permissions: ["x.read"]})

    for source <- Sources.all(), do: assert([_ | _] = source.events())
  end

  test "PN3 PN5 many pending things (thousands: the MCP test, on Postgres): exact totals, pages that add up, a digest that stays small" do
    w = setup()
    d = w.d
    now = d.clock.now(d.scope)

    for n <- 1..60 do
      at = DateTime.add(now, -n)

      :ok =
        d.handoffs.save(tx(d), %Handoff{
          id: "handoff_#{n}",
          sender: "pedro",
          to: "ana",
          anchor: %{type: :area, id: @area},
          area: @area,
          created_at: at,
          expires_at: DateTime.add(now, 86_400 + n),
          messages: [
            %{
              by: "pedro",
              key: "muse",
              key_id: "k-muse",
              text: "n#{n}",
              from_sender?: true,
              at: at
            }
          ]
        })

      :ok =
        d.gaps.save(tx(d), %Gap{
          id: "gap_#{n}",
          question: "Question #{n}?",
          area: @area,
          state: :open
        })
    end

    assert {:ok, %{totals: %{total: 120}, types: digest} = summary} =
             pending(w, "ana", %{summary: true})

    refute Map.has_key?(summary, :groups)
    assert Enum.map(digest, &{&1.type, &1.total}) == [handoff: 60, gap: 60]
    assert %{oldest: %{id: "handoff_60"}, next_expiry: %{id: "handoff_1"}} = hd(digest)
    assert byte_size(:erlang.term_to_binary(summary)) < 2000

    {:ok, first} = pending(w, "ana")
    ids = Enum.flat_map(first.groups, fn g -> Enum.map(g.items, & &1.id) end)
    assert ids == Enum.map(60..41//-1, &"handoff_#{&1}")

    # the gaps were written with no event: no date, and still a cursor that moves
    seen = walk(w, first.next_cursor, ids)
    assert length(seen) == 120
    assert length(Enum.uniq(seen)) == 120
  end

  defp walk(_w, nil, seen), do: seen

  defp walk(w, cursor, seen) do
    {:ok, page} = pending(w, "ana", %{cursor: cursor})
    assert page.totals.total == 120
    ids = Enum.flat_map(page.groups, fn g -> Enum.map(g.items, & &1.id) end)
    walk(w, page[:next_cursor], seen ++ ids)
  end
end
