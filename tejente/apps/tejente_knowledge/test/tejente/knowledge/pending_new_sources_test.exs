defmodule Tejente.Knowledge.PendingNewSourcesTest do
  # SPRINT-037 (PN19–PN24): the sources of outdated skills, access requests and pointers of `pending`, how
  # their tray follows them, and the sum of the agents of one person. In-memory world.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.AccessRequests.Application.Cancel
  alias Tejente.Knowledge.AccessRequests.Domain.AccessRequest
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, Send}

  alias Tejente.Knowledge.Pending.Application.{
    ApplyChanges,
    Pending,
    Rebuild,
    Sources,
    Today,
    Verify
  }

  alias Tejente.Knowledge.Pointers.Application.{Health, Revise}
  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.Pointers.Application.Verify, as: VerifyPointer
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Skills.Application.{Publish, Report, Retire}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Clock, TrayStore}

  @claude %{key: "claude-code", key_id: "key_a"}
  @muse %{key: "muse", key_id: "key_b"}
  @all Enum.map(Sources.all(), & &1.permission())
  @skill %{area: "projects", name: "review-plans"}

  defp world do
    w = Fixture.setup()
    %{w | d: %{w.d | trays: TrayStore}}
  end

  defp opts(key, extra \\ %{}), do: key |> Map.put(:permissions, @all) |> Map.merge(extra)

  defp items(w, actor, key, extra \\ %{}) do
    {:ok, %{groups: groups}} = Pending.run(w.d, actor, %{}, opts(key, extra))
    Enum.flat_map(groups, & &1.items)
  end

  # publishing a skill shares its package with who publishes: documents are not the matter here
  defp listed(w, actor, key, extra \\ %{}) do
    for i <- items(w, actor, key, extra), i.type != :document, do: {i.type, i.id}
  end

  defp tray_of(w, actor, key, extra \\ %{}) do
    {:ok, _} = Pending.run(w.d, actor, %{}, opts(key, extra))
    apply!(w)
  end

  defp apply!(w) do
    {:ok, result} = ApplyChanges.run(w.d)
    assert result.failed == []
    w
  end

  # the rows of the tray: what one item covers is kept too, and left out when read (PN6)
  defp stored(w, key) do
    for i <- TrayStore.items(w.d.scope, key.key_id), i.type != :document, do: {i.type, i.id}
  end

  # what the events kept is what rebuilding gives
  defp assert_rebuild_equal(w, key) do
    kept = w.d.scope |> TrayStore.items(key.key_id) |> Enum.sort_by(&{&1.type, &1.id})
    assert :built = Rebuild.key(w.d, key.key_id)
    assert w.d.scope |> TrayStore.items(key.key_id) |> Enum.sort_by(&{&1.type, &1.id}) == kept
  end

  defp decide!(w, actor, id, action, extra \\ %{}) do
    cmd = Map.merge(%{request_id: req(), ids: [id], action: action}, extra)
    assert {:ok, %{results: [%{ok: true}]}} = Decide.run(w.d, actor, cmd)
  end

  # ── skills ────────────────────────────────────────────────────────────────────────────────

  defp release!(w, version, extra) do
    cmd =
      Map.merge(
        %{
          request_id: req(),
          area: "projects",
          name: "review-plans",
          version: version,
          file: %{
            content: "PK-" <> version,
            name: "review-plans.zip",
            media_type: "application/zip"
          },
          confirm: true
        },
        extra
      )

    {:ok, published} = Publish.run(w.d, "pedro", cmd)
    decide!(w, "marta", published.version_id, :approve)
    published
  end

  defp report!(w, actor, key, version, extra \\ %{}) do
    cmd =
      Map.merge(
        @skill,
        Map.merge(%{version: version.number, sha256: version.sha256}, extra)
      )

    {:ok, r} = Report.run(w.d, actor, cmd, key)
    r
  end

  defp version!(w, number, extra \\ %{}) do
    published = release!(w, number, extra)
    version = w.d.skills.get_version(w.d.scope, published.version_id)

    %{
      number: number,
      sha256: version.package.sha256,
      skill_id: version.skill_id,
      id: version.id
    }
  end

  test "PN19 a key behind the approved version gets one item that closes with skill, gone on report" do
    w = world()
    v1 = version!(w, "1.0.0")
    report!(w, "pedro", @claude, v1)
    assert listed(w, "pedro", @claude) == []
    w = tray_of(w, "pedro", @claude)

    v2 = version!(w, "1.1.0")
    apply!(w)

    assert [%{type: :skill_update, id: skill, area: "projects"} = item] =
             items(w, "pedro", @claude, %{available: ["key_a", "key_b"]})
             |> Enum.reject(&(&1.type == :document))

    assert skill == v1.skill_id
    assert item.summary =~ "1.0.0"
    assert item.summary =~ "1.1.0"

    assert %{tool: "skill", action: "install", arguments: %{"id" => ^skill}} = item.closes_with
    assert {:skill_update, skill} in stored(w, @claude)
    assert_rebuild_equal(w, @claude)

    report!(w, "pedro", @claude, v2)
    apply!(w)
    # the notice of the network was not acknowledged: it stays as the handoff it is
    assert [{:handoff, _}] = listed(w, "pedro", @claude)
    refute {:skill_update, v1.skill_id} in stored(w, @claude)
    assert_rebuild_equal(w, @claude)
  end

  test "PN19 another agent of the person, which carries nothing, is not told of the delay" do
    w = world()
    v1 = version!(w, "1.0.0")
    report!(w, "pedro", @claude, v1)
    _ = version!(w, "1.1.0")

    assert listed(w, "pedro", @muse, %{available: ["key_a", "key_b"]}) == []
  end

  test "PN19 the notice of the network about the skill is the same matter as the delay (PN6)" do
    w = world()
    v1 = version!(w, "1.0.0")
    report!(w, "pedro", @claude, v1)
    _ = version!(w, "1.1.0")

    assert [{:skill_update, _}] = listed(w, "pedro", @claude)
  end

  test "PN19 a retired version with another one offered counts; with nothing to install it does not" do
    w = world()
    v1 = version!(w, "1.0.0")
    v2 = version!(w, "1.1.0")
    report!(w, "pedro", @claude, v2)
    w = tray_of(w, "pedro", @claude)

    retire = fn number ->
      {:ok, _} =
        Retire.run(
          w.d,
          "marta",
          Map.merge(@skill, %{request_id: req(), version: number, reason: "bad"})
        )
    end

    retire.("1.1.0")
    apply!(w)
    assert {:skill_update, v1.skill_id} in listed(w, "pedro", @claude)
    assert {:skill_update, v1.skill_id} in stored(w, @claude)

    retire.("1.0.0")
    apply!(w)
    refute {:skill_update, v1.skill_id} in listed(w, "pedro", @claude)
    refute {:skill_update, v1.skill_id} in stored(w, @claude)
  end

  test "PN20 what an agent says it has, which no event tells, moves its tray" do
    w = world()
    v1 = version!(w, "1.0.0")
    report!(w, "pedro", @claude, v1)

    _ =
      version!(w, "1.1.0", %{compatibility: %{agents: [], requires: ["bash"]}})

    w = tray_of(w, "pedro", @claude)
    refute Enum.any?(stored(w, @claude), &match?({:skill_update, _}, &1))

    # the same version again: nothing is installed, only what the agent has
    assert %{state: :unchanged} =
             report!(w, "pedro", @claude, v1, %{agent: %{kind: "claude-code", has: ["bash"]}})

    apply!(w)
    assert {:skill_update, v1.skill_id} in stored(w, @claude)
    assert_rebuild_equal(w, @claude)
  end

  # ── access requests ───────────────────────────────────────────────────────────────────────

  defp access_request!(w, requester, area \\ "building-solutions") do
    {:ok, request} =
      AccessRequest.new(
        %{
          id: "areq_" <> req(),
          area: area,
          requester: requester,
          reason: "To prepare the Zurbaran offer."
        },
        Clock.now(w.d.scope)
      )

    :ok = w.d.access_requests.save_request(struct(Tx, Map.from_struct(w.d.scope)), request)
    request
  end

  test "PN21 an access request reaches only who decides its area, with who and what for" do
    w = world()
    w = tray_of(w, "ana", @claude)
    request = access_request!(w, "pedro")
    TrayStore.note(Fixture.tx(w.d), "AccessRequested")
    apply!(w)

    assert [%{type: :access, id: id, urgency: :blocks} = item] = items(w, "ana", @claude)
    assert id == request.id
    assert item.summary =~ "pedro"
    assert item.summary =~ "To prepare the Zurbaran offer."
    assert %{tool: "decide", action: "approve", other_actions: ["reject"]} = item.closes_with
    assert stored(w, @claude) == [access: id]
    assert_rebuild_equal(w, @claude)

    for other <- ~w(marta rosa pedro) do
      assert listed(w, other, @muse) == [], other
    end

    decide!(w, "ana", id, :reject, %{reason: "Not now."})
    apply!(w)
    assert listed(w, "ana", @claude) == []
    assert stored(w, @claude) == []
    assert_rebuild_equal(w, @claude)
  end

  test "PN20 a cancelled access request, which no event tells, leaves the tray" do
    w = world()
    request = access_request!(w, "pedro")
    w = tray_of(w, "ana", @claude)
    assert stored(w, @claude) == [access: request.id]

    {:ok, _} = Cancel.run(w.d, "pedro", %{request_id: req(), id: request.id})
    assert listed(w, "ana", @claude) == []
    apply!(w)
    assert stored(w, @claude) == []
    assert_rebuild_equal(w, @claude)
  end

  # ── pointers ──────────────────────────────────────────────────────────────────────────────

  defp entity!(w) do
    {:ok, _} =
      DeclareType.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        name: "sistema",
        kind: :system
      })

    {:ok, %{entity_id: id}} =
      Create.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        type: "sistema",
        name: "ERP"
      })

    id
  end

  defp pointer!(w, erp) do
    {:ok, r} =
      ProposePointer.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "Client balance",
        description: "What a client owes.",
        destination: erp,
        mcp: %{name: "erp-mcp"},
        tool: "get_client"
      })

    r.pointer_id
  end

  test "PN23 a pointer proposal and a change of instructions reach the owner and leave when decided" do
    w = world()
    erp = entity!(w)
    w = tray_of(w, "marta", @claude)
    id = pointer!(w, erp)
    apply!(w)

    assert [%{type: :pointer, id: ^id, urgency: :blocks} = item] = items(w, "marta", @claude)
    assert item.summary =~ "Client balance"
    assert %{tool: "decide", action: "approve"} = item.closes_with
    assert stored(w, @claude) == [pointer: id]
    assert listed(w, "pedro", @muse) == []

    decide!(w, "marta", id, :approve)
    apply!(w)
    assert listed(w, "marta", @claude) == []
    assert stored(w, @claude) == []

    {:ok, %{revision_id: revision}} =
      Revise.run(w.d, "pedro", %{request_id: req(), id: id, tool: "get_balance"})

    apply!(w)
    assert listed(w, "marta", @claude) == [pointer: revision]
    assert stored(w, @claude) == [pointer: revision]
    assert_rebuild_equal(w, @claude)

    decide!(w, "marta", revision, :reject, %{reason: "No."})
    apply!(w)
    assert listed(w, "marta", @claude) == []
    assert stored(w, @claude) == []
    assert_rebuild_equal(w, @claude)
  end

  test "PN23 a broken pointer, with its notice and then its gap, is one item until verified" do
    w = world()
    erp = entity!(w)
    id = pointer!(w, erp)
    decide!(w, "marta", id, :approve)
    w = tray_of(w, "marta", @claude)

    {:ok, _} =
      VerifyPointer.run(w.d, "pedro", %{
        request_id: req(),
        id: id,
        outcome: :broken,
        reason: "The tool is gone."
      })

    apply!(w)
    assert [%{type: :pointer, id: ^id, urgency: :blocks} = item] = items(w, "marta", @claude)
    assert %{tool: "pointer", action: "verify"} = item.closes_with
    assert {:pointer, id} in stored(w, @claude)

    Clock.advance_days(w.env, 4)
    {:ok, %{gaps: [_gap]}} = Health.run(w.d)
    apply!(w)
    assert listed(w, "marta", @claude) == [pointer: id]
    assert_rebuild_equal(w, @claude)

    {:ok, _} = VerifyPointer.run(w.d, "marta", %{request_id: req(), id: id, outcome: :ok})
    apply!(w)
    # the notice is still a handoff to acknowledge
    assert [{:handoff, handoff}] = listed(w, "marta", @claude)
    assert stored(w, @claude) == [handoff: handoff]

    {:ok, _} =
      Acknowledge.run(w.d, "marta", %{request_id: req(), handoff_id: handoff}, @claude)

    apply!(w)
    assert listed(w, "marta", @claude) == []
    assert stored(w, @claude) == []
    assert_rebuild_equal(w, @claude)
  end

  test "PN24 a pointer that goes stale by the clock enters with no event" do
    w = world()
    erp = entity!(w)
    id = pointer!(w, erp)
    decide!(w, "marta", id, :approve)
    w = tray_of(w, "marta", @claude)
    assert stored(w, @claude) == []

    Clock.advance_days(w.env, 366)

    assert [%{type: :pointer, id: ^id, urgency: :expires, expires_at: %DateTime{}}] =
             items(w, "marta", @claude)

    apply!(w)
    assert stored(w, @claude) == [pointer: id]
    assert_rebuild_equal(w, @claude)
    assert {:ok, %{repaired: 0}} = Verify.run(w.d)
  end

  # ── the sum of the agents of a person ─────────────────────────────────────────────────────

  defp agent(w, key, permissions \\ @all),
    do: Map.merge(key, %{deps: w.d, permissions: permissions})

  defp today(_w, actor, agents, opts \\ %{}) do
    {:ok, result} = Today.run(actor, agents, Map.put_new(opts, :available, ["key_a", "key_b"]))
    result
  end

  defp rows(result),
    do: for(g <- result.groups, row <- g.items, do: {row.item.type, row.item.id, row.via})

  defp send!(w, to, agent) do
    {:ok, sent} =
      Send.run(
        w.d,
        "pedro",
        %{request_id: req(), to: to, area: "projects", text: "Look.", agent: agent},
        %{key: "web", key_id: "web"}
      )

    sent.handoff_id
  end

  test "PN22 the person sees each matter once, with the agents it waits for, in the order of pending" do
    w = world()
    erp = entity!(w)
    pointer = pointer!(w, erp)
    for_claude = send!(w, "marta", %{id: "key_a", name: "claude-code"})
    for_any = send!(w, "marta", nil)

    result = today(w, "marta", [agent(w, @claude), agent(w, @muse)])

    assert result.total == 3

    assert Enum.sort(rows(result)) ==
             Enum.sort([
               {:handoff, for_claude, ["claude-code"]},
               {:handoff, for_any, ["claude-code", "muse"]},
               {:pointer, pointer, ["claude-code", "muse"]}
             ])

    assert Enum.map(result.groups, &{&1.type, &1.total}) == [handoff: 2, pointer: 1]
    # nothing is asked for: looking makes no tray
    assert TrayStore.list(w.d.scope) == []
  end

  test "PN22 it shows what each key may read, from its tray or the tables, and counts all of them" do
    w = world()
    erp = entity!(w)
    pointer = pointer!(w, erp)
    handoff = send!(w, "marta", nil)
    w = tray_of(w, "marta", @claude)

    agents = [
      agent(w, @claude),
      agent(w, @muse, ["knowledge.pointer.read"])
    ]

    result = today(w, "marta", agents)

    assert Enum.sort(rows(result)) ==
             Enum.sort([
               {:handoff, handoff, ["claude-code"]},
               {:pointer, pointer, ["claude-code", "muse"]}
             ])

    one = today(w, "marta", agents, %{per_type: 0})
    assert one.total == 2
    assert Enum.all?(one.groups, &(&1.items == []))
  end

  test "PN22 what the person does not see is not there" do
    w = world()
    erp = entity!(w)
    pointer!(w, erp)
    send!(w, "marta", nil)

    assert today(w, "luis", [agent(w, @claude)]) == %{total: 0, groups: []}
  end

  test "PN25 headline counts what waits and names the type of the most urgent" do
    w = world()

    assert {:ok, empty} = Pending.run(w.d, "marta", %{headline: true}, opts(@claude))
    assert empty == %{total: 0}

    erp = entity!(w)
    pointer!(w, erp)

    assert {:ok, %{total: 1, most_urgent: :pointer}} =
             Pending.run(w.d, "marta", %{headline: true}, opts(@claude))
  end
end
