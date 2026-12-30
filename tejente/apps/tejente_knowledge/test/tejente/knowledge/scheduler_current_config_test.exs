defmodule Tejente.Knowledge.SchedulerCurrentConfigTest do
  # PF13: what a round shared may say there is something to do; nothing is written, told or dropped with it.
  # One case per process: something changed after the shared load is honoured.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1, link: 4, link: 5]

  alias Tejente.Knowledge.AccessRequests.Application.ExpireGrants
  alias Tejente.Knowledge.AccessRequests.Domain.{AccessGrant, AccessRequest}
  alias Tejente.Knowledge.Cases.Application.{Start, SweepLate}
  alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims}
  alias Tejente.Knowledge.Disputes.Application.{Dispute, EscalateDisputes}
  alias Tejente.Knowledge.Documents.Application.{Deposit, ExpireDocuments}
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.ExternalSystems.Application.Deliver
  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, ExpireHandoffs, Send}
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Sources, Verify}
  alias Tejente.Knowledge.Pointers.Application.Health
  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.Search.Application.IndexClaimAliases
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Skills.Application.{Follow, Publish}
  alias Tejente.Knowledge.Subscriptions.Application.Subscribe
  alias Tejente.Knowledge.Test.{Fixture, NoAreas, NoticesWorld, OldAccess, OldOwners, Shared}
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env, OMap, Sender, TrayStore}
  alias Tejente.Knowledge.Test.SystemPhaseWorld
  alias Tejente.Knowledge.Work.Application.Create, as: CreateWork
  alias Tejente.Knowledge.Work.Application.{NotifyOverdue, Update}
  alias Tejente.Knowledge.Workflows.Application.Propose, as: ProposeWorkflow

  defp world(opts \\ []), do: Fixture.setup(opts)

  defp summaries(w, who),
    do: w |> delivered(who) |> Enum.flat_map(fn n -> Enum.map(n.notice.items, & &1.summary) end)

  defp handoffs(w), do: w.d.handoffs.list(w.d.scope)

  test "PF13 nothing found loads nothing; found with a shared configuration is looked for again with the current one" do
    d = world().d
    shared = Shared.watched(d)

    assert {^shared, []} = Deps.deciding(shared, fn _ -> [] end)
    refute_received :loaded

    assert {^d, [:now]} =
             Deps.deciding(shared, fn found -> [if(found.current, do: :old, else: :now)] end)

    assert_received :loaded

    assert {^d, [1]} = Deps.deciding(d, fn _ -> [1] end)
    refute_received :loaded
  end

  test "PF13 who subscribed after the shared load hears a claim expired" do
    w = world()
    claim = active_claim(w, area: "regulations", text: "The limit of zone B is 0.41.")

    {:ok, _} =
      Subscribe.run(w.d, "marta", %{
        request_id: req(),
        target: %{claim: claim},
        events: [:expiry],
        until: ~U[2027-09-01 00:00:00Z]
      })

    Clock.advance_days(w.env, 200)
    assert {:ok, %{expired: [^claim]}} = ExpireClaims.run(Shared.before(w.d, access: OldAccess))
    assert Enum.any?(summaries(w, "marta"), &(&1 =~ "ClaimExpired"))
  end

  test "PF13 claims already warned are nothing to do" do
    w = world()
    claim = active_claim(w, area: "regulations", text: "The limit of zone B is 0.41.")
    Clock.advance_days(w.env, 175)
    assert {:ok, %{warned: [^claim]}} = ExpireClaims.run(w.d)

    assert {:ok, %{warned: [], expired: []}} = ExpireClaims.run(Shared.watched(w.d))
    refute_received :loaded
  end

  test "PF13 a dispute is escalated to who decides in the area now" do
    w = world()
    claim = active_claim(w, area: "building-solutions", text: "Facades use 8 cm of wool.")

    {:ok, _} =
      Dispute.run(w.d, "pedro", %{
        request_id: req(),
        id: claim,
        type: :doubtful,
        reason: "Too thin."
      })

    Clock.advance_days(w.env, 30)

    assert {:ok, %{escalated: [%{to: "role:quality-lead"}]}} =
             EscalateDisputes.run(Shared.before(w.d, areas: OldOwners))
  end

  test "PF13 a late work tells the owner the area has now" do
    w = world()

    {:ok, _} =
      CreateWork.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        title: "Report",
        due_at: "2026-12-11T10:00:00Z"
      })

    Clock.advance_days(w.env, 3)
    {:ok, %{notified: [_]}} = NotifyOverdue.run(Shared.before(w.d, areas: OldOwners))
    assert summaries(w, "role:partner") != []
    assert summaries(w, "role:before") == []
  end

  test "PF13 a late phase tells the owner the area has now" do
    w = world()

    phases = [
      %{
        name: "Draft",
        responsible: %{person: "pedro"},
        expected_time: "P2D",
        closes: "c",
        work_title: "Draft {case}",
        next: "Send"
      },
      %{name: "Send", responsible: %{person: "ana"}, closes: "c", work_title: "Send {case}"}
    ]

    {:ok, flow} =
      ProposeWorkflow.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "Flow",
        phases: phases
      })

    {:ok, _} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [flow.version_id], action: :approve})

    {:ok, %{work_id: work}} =
      Start.run(w.d, "marta", %{request_id: req(), area: "projects", name: "Acme"})

    [handoff] = Enum.filter(handoffs(w), &(&1.anchor.id == work))
    key = %{key: "pedro", key_id: "pedro", available: ["pedro"]}

    {:ok, _} =
      Acknowledge.run(w.d, "pedro", %{request_id: req(), handoff_id: handoff.id}, key)

    {:ok, _} = Update.run(w.d, "pedro", %{request_id: req(), id: work, state: :in_progress}, key)

    Clock.advance_days(w.env, 3)
    assert {:ok, %{late: [^work]}} = SweepLate.run(Shared.before(w.d, areas: OldOwners))
    assert Enum.any?(summaries(w, "role:partner"), &(&1 =~ "Fase con retraso"))
    assert summaries(w, "role:before") == []
  end

  test "PF13 a stale pointer is told to the owner the area has now" do
    w = world()

    {:ok, _} =
      DeclareType.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        name: "sistema",
        kind: :system
      })

    {:ok, %{entity_id: erp}} =
      Create.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        type: "sistema",
        name: "ERP"
      })

    {:ok, %{pointer_id: pointer}} =
      ProposePointer.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "ERP clients",
        description: "Billing",
        destination: erp,
        mcp: %{name: "erp-mcp"},
        tool: "get_client"
      })

    {:ok, _} = Decide.run(w.d, "marta", %{request_id: req(), ids: [pointer], action: :approve})

    Clock.advance_days(w.env, 400)

    assert {:ok, %{stale: [^pointer], notified: [^pointer]}} =
             Health.run(Shared.before(w.d, areas: OldOwners))

    assert [%{to: "role:partner"}] = handoffs(w)
  end

  test "PF13 a required skill is followed up with the owner the area has now" do
    w = world()

    {:ok, published} =
      Publish.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "review-plans",
        version: "1.0.0",
        file: %{
          content: "PK-version-one",
          name: "review-plans.zip",
          media_type: "application/zip"
        },
        confirm: true
      })

    {:ok, _} =
      Decide.run(w.d, "marta", %{
        request_id: req(),
        ids: [published.version_id],
        action: :approve,
        level: :required,
        audience: %{people: ["pedro"]}
      })

    assert {:ok, %{notified: [%{owner: true}]}} =
             Follow.run(Shared.before(w.d, areas: OldOwners))

    assert summaries(w, "role:partner") != []
    assert summaries(w, "role:before") == []

    assert {:ok, %{notified: []}} = Follow.run(Shared.watched(w.d))
    refute_received :loaded
  end

  test "PF13 a case in an area created after the shared load is not dropped" do
    w = SystemPhaseWorld.world()
    Sender.answer(w.env, {:ok, 204})
    SystemPhaseWorld.delivery!(w)
    SystemPhaseWorld.to_system!(w, NoticesWorld.start!(w))

    assert {:ok, %{sent: sent}} = Deliver.run(Shared.before(w.d, areas: NoAreas))
    assert sent > 0
  end

  test "PF13 an unanswered phase is told to the owner the area has now" do
    w = SystemPhaseWorld.world()
    Sender.answer(w.env, {:ok, 204})
    SystemPhaseWorld.delivery!(w)
    id = SystemPhaseWorld.to_system!(w, NoticesWorld.start!(w))
    {:ok, _} = Deliver.run(w.d)
    Clock.advance_days(w.env, 8)

    {:ok, _} = Deliver.run(Shared.before(w.d, areas: OldOwners))

    assert [%{to: "role:partner"}] =
             Enum.filter(handoffs(w), &(&1.anchor.id == id and &1.sender == "system"))
  end

  test "PF13 the aliases switched off after the shared load are not written" do
    w = world()
    id = active_claim(w, area: "building-solutions", text: "Flat roofs use EPDM membranes.")
    imported = %{claim(w, id) | import: %{job: "job_1", questions: ["Which membrane?"]}}
    :ok = w.d.claims.save(tx(w.d), imported)
    off = %{w.d | config: %{w.d.config | index_aliases: false}}

    assert {:ok, %{indexed: 0, failed: 0}} = IndexClaimAliases.run(Shared.before(w.d, [], off))
    refute Enum.any?(OMap.entries(db(w).lexical), fn {id, _} -> String.contains?(id, "#") end)
  end

  @permissions Enum.map(Sources.all(), & &1.permission())

  test "PF13 a tray is not checked against who was in the network before" do
    w = world()
    w = %{w | d: %{w.d | trays: TrayStore}}
    key = %{key: "claude", key_id: "k-claude", permissions: @permissions}

    {:ok, _} =
      Send.run(
        w.d,
        "pedro",
        %{request_id: req(), to: "ana", area: "projects", text: "Look."},
        %{key: "muse", key_id: "k-muse"}
      )

    {:ok, _} = Pending.run(w.d, "ana", %{}, key)
    {:ok, _} = ApplyChanges.run(w.d)
    Clock.advance_days(w.env, 1)
    items = TrayStore.items(w.d.scope, "k-claude")
    assert items != []

    assert {:ok, %{checked: 1, repaired: 0}} =
             Verify.run(Shared.before(w.d, access: OldAccess))

    assert TrayStore.items(w.d.scope, "k-claude") == items
  end

  # these four write nothing that the configuration decides in a way a test can see: they ask for it

  test "PF13 a custody is ended with the configuration of now" do
    w = world()

    {:ok, %{document_id: id}} =
      Deposit.run(
        w.d,
        "pedro",
        %{
          request_id: req(),
          area: "projects",
          title: "Plan",
          text: "Plan.",
          retain_until: ~U[2026-12-11 00:00:00Z]
        },
        %{key: "muse"}
      )

    assert {:ok, %{retired: []}} = ExpireDocuments.run(Shared.watched(w.d))
    refute_received :loaded

    Clock.advance_days(w.env, 2)
    assert {:ok, %{retired: [^id]}} = ExpireDocuments.run(Shared.watched(w.d))
    assert_received :loaded
  end

  test "PF13 a handoff is expired with the configuration of now" do
    w = world()

    {:ok, %{handoff_id: id}} =
      Send.run(
        w.d,
        "pedro",
        %{request_id: req(), to: "ana", area: "projects", text: "Look.", expires_in_days: 2},
        %{key: "muse", key_id: "k-muse"}
      )

    assert {:ok, %{expired: []}} = ExpireHandoffs.run(Shared.watched(w.d))
    refute_received :loaded

    Clock.advance_days(w.env, 3)
    assert {:ok, %{expired: [^id]}} = ExpireHandoffs.run(Shared.watched(w.d))
    assert_received :loaded
  end

  test "PF13 an access grant is closed with the configuration of now" do
    w = world()
    now = w.d.clock.now(w.d.scope)

    request = %AccessRequest{
      id: "areq_1",
      area: "regulations",
      level: :read,
      requester: "eva",
      reason: "audit",
      created_at: now,
      state: :approved
    }

    grant = %AccessGrant{
      id: "agrant_1",
      area: "regulations",
      beneficiary: "eva",
      level: :read,
      until: DateTime.add(now, 60),
      granted_by: "luis",
      granted_at: now,
      request: "areq_1"
    }

    w.d.uow.in_area(w.d.scope, "regulations", fn tx ->
      :ok = w.d.access_requests.save_request(tx, request)
      w.d.access_requests.save_grant(tx, grant)
    end)

    assert {:ok, %{expired: []}} = ExpireGrants.run(Shared.watched(w.d))
    refute_received :loaded

    Clock.advance_days(w.env, 1)
    assert {:ok, %{expired: ["agrant_1"]}} = ExpireGrants.run(Shared.watched(w.d))
    assert_received :loaded
    assert Enum.any?(Env.db(w.d.scope).events, &(&1.type == "AccessExpired"))
  end
end
