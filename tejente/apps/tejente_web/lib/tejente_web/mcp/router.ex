defmodule TejenteWeb.Mcp.Router do
  @moduledoc """
  The MCP server of a network (`/n/:network/mcp`, ADR-024, ADR-031) on phantom_mcp: the
  2026-07-28 stateless revision, the older ones through `initialize`, and the Events
  extension. Tools are thin adapters over the use cases (`TejenteWeb.Mcp.Tools.*`).

  `connect/2` is the edge: the API key (already turned into an agent actor by `ApiAuth`) must
  belong to the network in the path **and** be scoped to it (ADR-034). The domain actor and the
  network go to `session.assigns`; a key of acme never reads globex, even when its owner is a
  member there, and a key created before network scoping is refused until recreated.
  """
  use Phantom.Router,
    name: "tejente",
    vsn: "0.1.0",
    instructions:
      "Tools of Tejente. Call whoami to see who you are and what you may do. " <>
        "Ask it any question whose answer you do not know or are not sure about, even if you " <>
        "think nobody wrote it down: it answers with an owned claim, or tells you it does not " <>
        "know (`outcome: none`) — never guess in that case. A result of type `pointer` is live " <>
        "data, not a value: follow its `instruction` and never answer with its text. A result " <>
        "with `pointers` gives the criterion: get the live data by following each pointer's `instruction`. " <>
        "Before acting for the company (sending, committing, spending, publishing, deleting), " <>
        "search for its criterion, and for what hangs on whom it affects (entity), even if " <>
        "nobody asks you to, and read every result. If it is forbidden, do not execute it. If it " <>
        "needs somebody else's approval, prepare the action and do not execute it without their own " <>
        "yes. If there is no criterion, use report_gap, and ask your person before anything that " <>
        "cannot be undone unless they already ordered that very action.",
    secret_key_base: {Application, :fetch_env!, [:tejente_web, :mcp_secret_key_base]},
    request_state_salt: "tejente mcp request_state v1",
    events: [
      webhook_store: TejenteWeb.Mcp.WebhookStore,
      webhook_default_ttl_ms: to_timeout(hour: 24),
      webhook_min_ttl_ms: to_timeout(minute: 1),
      webhook_max_ttl_ms: to_timeout(day: 7),
      webhook_retry_backoff: [1_000, 4_000, 16_000, 64_000],
      allow_private_webhook_urls:
        Application.compile_env(:tejente_web, :allow_private_webhook_urls, false)
    ]

  alias Phantom.Session
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Networks.Memberships.Application.ResolveMember
  alias Tejente.Shared.Actor
  alias Tejente.Shared.Authorization
  alias TejenteWeb.Composition
  alias TejenteWeb.Mcp.Tools

  alias TejenteWeb.Mcp.{Definitions, Deliveries, Events, PublishedSchema}

  tool(:whoami, Tools,
    description: Definitions.Whoami.description(),
    input_schema: Definitions.Whoami.schema(),
    read_only: true,
    open_world: false
  )

  # The listed schemas are for the client to read; the ones that validate stay as `Definitions` has them.
  defoverridable dispatch_method: 4

  @impl true
  def dispatch_method("tools/list", params, request, session) do
    case super("tools/list", params, request, session) do
      {:reply, %{tools: tools} = result, session} ->
        {:reply, %{result | tools: Enum.map(tools, &PublishedSchema.tool/1)}, session}

      other ->
        other
    end
  end

  # MC26-MC29 (ADR-112): the webhook of a subscription may be delivered by another server
  def dispatch_method("events/subscribe" = method, params, request, session),
    do:
      Deliveries.subscribe(__MODULE__, params, session, fn ->
        super(method, params, request, session)
      end)

  def dispatch_method("events/unsubscribe" = method, params, request, session),
    do:
      Deliveries.unsubscribe(__MODULE__, params, session, fn ->
        super(method, params, request, session)
      end)

  def dispatch_method(method, params, request, session),
    do: super(method, params, request, session)

  tool(:onboarding, Tools,
    description: Definitions.Onboarding.description(),
    input_schema: Definitions.Onboarding.schema(),
    read_only: false,
    destructive: false,
    idempotent: true,
    open_world: false
  )

  tool(:pending, Tools,
    description: Definitions.Pending.description(),
    input_schema: Definitions.Pending.schema(),
    read_only: true,
    open_world: false
  )

  tool(:help, Tools,
    description: Definitions.Help.description(),
    input_schema: Definitions.Help.schema(),
    read_only: true,
    open_world: false
  )

  tool(:listen, Tools,
    description: Definitions.Listen.description(),
    input_schema: Definitions.Listen.schema(),
    read_only: true,
    open_world: false
  )

  tool(:list_areas, Tools,
    description: Definitions.ListAreas.description(),
    input_schema: Definitions.ListAreas.schema(),
    read_only: true,
    open_world: false
  )

  tool(:explore, Tools,
    description: Definitions.Explore.description(),
    input_schema: Definitions.Explore.schema(),
    read_only: false,
    destructive: false,
    open_world: false
  )

  tool(:who_knows, Tools,
    description: Definitions.WhoKnows.description(),
    input_schema: Definitions.WhoKnows.schema(),
    read_only: true,
    open_world: false
  )

  tool(:search, Tools,
    description: Definitions.Search.description(),
    input_schema: Definitions.Search.schema(),
    read_only: true,
    open_world: false
  )

  tool(:list_claims, Tools,
    description: Definitions.ListClaims.description(),
    input_schema: Definitions.ListClaims.schema(),
    read_only: true,
    open_world: false
  )

  tool(:trace, Tools,
    description: Definitions.Trace.description(),
    input_schema: Definitions.Trace.schema(),
    read_only: true,
    open_world: false
  )

  tool(:neighbours, Tools,
    description: Definitions.Neighbours.description(),
    input_schema: Definitions.Neighbours.schema(),
    read_only: true,
    open_world: false
  )

  tool(:paths, Tools,
    description: Definitions.Paths.description(),
    input_schema: Definitions.Paths.schema(),
    read_only: true,
    open_world: false
  )

  tool(:history, Tools,
    description: Definitions.History.description(),
    input_schema: Definitions.History.schema(),
    read_only: true,
    open_world: false
  )

  tool(:catch_up, Tools,
    description: Definitions.CatchUp.description(),
    input_schema: Definitions.CatchUp.schema(),
    read_only: true,
    open_world: false
  )

  tool(:propose, Tools,
    description: Definitions.Propose.description(),
    input_schema: Definitions.Propose.schema(),
    read_only: false,
    destructive: false,
    idempotent: true,
    open_world: false
  )

  tool(:ingest, Tools,
    description: Definitions.Ingest.description(),
    input_schema: Definitions.Ingest.schema(),
    read_only: false,
    destructive: false,
    idempotent: true,
    open_world: false
  )

  tool(:link, Tools,
    description: Definitions.Link.description(),
    input_schema: Definitions.Link.schema(),
    read_only: false,
    destructive: false,
    idempotent: true,
    open_world: false
  )

  tool(:dispute, Tools,
    description: Definitions.Dispute.description(),
    input_schema: Definitions.Dispute.schema(),
    read_only: false,
    destructive: false,
    idempotent: true,
    open_world: false
  )

  tool(:report_gap, Tools,
    description: Definitions.ReportGap.description(),
    input_schema: Definitions.ReportGap.schema(),
    read_only: false,
    destructive: false,
    idempotent: true,
    open_world: false
  )

  tool(:subscribe, Tools,
    description: Definitions.Subscribe.description(),
    input_schema: Definitions.Subscribe.schema(),
    read_only: false,
    destructive: false,
    idempotent: true,
    open_world: false
  )

  tool(:list_subscriptions, Tools,
    description: Definitions.ListSubscriptions.description(),
    input_schema: Definitions.ListSubscriptions.schema(),
    read_only: true,
    open_world: false
  )

  tool(:decide, Tools,
    description: Definitions.Decide.description(),
    input_schema: Definitions.Decide.schema(),
    read_only: false,
    destructive: true,
    idempotent: true,
    open_world: false
  )

  tool(:get_claim, Tools,
    description: Definitions.GetClaim.description(),
    input_schema: Definitions.GetClaim.schema(),
    read_only: true,
    open_world: false
  )

  tool(:list_imports, Tools,
    description: Definitions.ListImports.description(),
    input_schema: Definitions.ListImports.schema(),
    read_only: true,
    open_world: false
  )

  tool(:update_gap, Tools,
    description: Definitions.UpdateGap.description(),
    input_schema: Definitions.UpdateGap.schema(),
    read_only: false,
    destructive: false,
    open_world: false
  )

  tool(:move_claim, Tools,
    description: Definitions.MoveClaim.description(),
    input_schema: Definitions.MoveClaim.schema(),
    read_only: false,
    destructive: false,
    open_world: false
  )

  tool(:expect_questions, Tools,
    description: Definitions.ExpectQuestions.description(),
    input_schema: Definitions.ExpectQuestions.schema(),
    read_only: false,
    destructive: false,
    open_world: false
  )

  tool(:manage_areas, Tools,
    description: Definitions.ManageAreas.description(),
    input_schema: Definitions.ManageAreas.schema(),
    read_only: false,
    destructive: true,
    idempotent: true,
    open_world: false
  )

  tool(:custody, Tools,
    description: Definitions.Custody.description(),
    input_schema: Definitions.Custody.schema(),
    read_only: false,
    destructive: true,
    open_world: false
  )

  tool(:secret, Tools,
    description: Definitions.Secret.description(),
    input_schema: Definitions.Secret.schema(),
    read_only: false,
    destructive: true,
    open_world: false
  )

  tool(:work, Tools,
    description: Definitions.Work.description(),
    input_schema: Definitions.Work.schema(),
    read_only: false,
    destructive: false,
    open_world: false
  )

  tool(:entity, Tools,
    description: Definitions.Entity.description(),
    input_schema: Definitions.Entity.schema(),
    read_only: false,
    destructive: true,
    open_world: false
  )

  tool(:pointer, Tools,
    description: Definitions.Pointer.description(),
    input_schema: Definitions.Pointer.schema(),
    read_only: false,
    destructive: true,
    open_world: false
  )

  tool(:workflow, Tools,
    description: Definitions.Workflow.description(),
    input_schema: Definitions.Workflow.schema(),
    read_only: false,
    destructive: true,
    open_world: false
  )

  tool(:form, Tools,
    description: Definitions.Form.description(),
    input_schema: Definitions.Form.schema(),
    read_only: false,
    destructive: true,
    open_world: false
  )

  tool(:access, Tools,
    description: Definitions.Access.description(),
    input_schema: Definitions.Access.schema(),
    read_only: false,
    destructive: false,
    open_world: false
  )

  tool(:skill, Tools,
    description: Definitions.Skill.description(),
    input_schema: Definitions.Skill.schema(),
    read_only: false,
    destructive: false,
    open_world: false
  )

  tool(:handoff, Tools,
    description: Definitions.Handoff.description(),
    input_schema: Definitions.Handoff.schema(),
    read_only: false,
    destructive: false,
    open_world: false
  )

  tool(:role, Tools,
    description: Definitions.Role.description(),
    input_schema: Definitions.Role.schema(),
    read_only: false,
    destructive: true,
    idempotent: true,
    open_world: false
  )

  tool(:member, Tools,
    description: Definitions.Member.description(),
    input_schema: Definitions.Member.schema(),
    read_only: false,
    destructive: true,
    idempotent: true,
    open_world: false
  )

  tool(:agent_key, Tools,
    description: Definitions.AgentKey.description(),
    input_schema: Definitions.AgentKey.schema(),
    read_only: false,
    destructive: true,
    idempotent: true,
    open_world: false
  )

  tool(:admin_log, Tools,
    description: Definitions.AdminLog.description(),
    input_schema: Definitions.AdminLog.schema(),
    read_only: true,
    destructive: false,
    idempotent: true,
    open_world: false
  )

  for {name, description} <- [
        {"knowledge.change",
         "A claim of the network or area was published, changed, archived or merged."},
        {"knowledge.expiry", "A claim was warned, expired or renewed."},
        {"knowledge.dispute", "A dispute was opened, got evidence, was escalated or resolved."},
        {"knowledge.suspicion", "A claim became suspect or its suspicion was cleared."},
        {"knowledge.custody",
         "A document was deposited, shared or retired. Without area: what was sent to you."},
        {"knowledge.handoff",
         "Somebody handed you something, answered, or replaced a handoff with a newer one. No arguments."},
        {"knowledge.work",
         "Work was created, assigned, changed state, closed or ran late. Without area: the work that is yours."},
        {"knowledge.workflow", Events.workflow_description()}
      ] do
    @description description
    event(name, Events,
      input_schema: Events.input_schema(name),
      payload_schema: Events.payload_schema(),
      delivery: [:poll, :push, :webhook],
      poll_interval: Application.compile_env(:tejente_web, :events_poll_ms, 5_000)
    )
  end

  @impl true
  def authorize_event_subscription(name, args, session), do: Events.authorize(name, args, session)

  # Tools a key does not even see without the capability to read claims (MC9).
  @claim_reads ~w(neighbours paths)
  @p_read Permissions.fetch!("knowledge.claim.read")

  @impl true
  def connect(session, %Plug.Conn{} = conn) do
    actor = conn.assigns[:current_actor]
    network = conn.path_params["network"]

    with %Actor{kind: kind} when kind in [:agent, :user] <- actor,
         :ok <- key_for_network(actor, network),
         {:ok, member} <-
           ResolveMember.run(%{user_id: Actor.principal_id(actor), network: network}),
         {:ok, config, _status} <- Composition.load_config(member.network) do
      {:ok,
       session
       |> only_usable_tools(actor)
       |> only_followable_events(actor)
       |> Session.put_principal("#{member.network}:#{member.actor.id}")
       |> Session.assign(
         network: member.network,
         network_status: member.network_status,
         member: member.actor,
         member_admin: member.admin,
         member_joined_at: member.joined_at,
         wake_on_handoff: member.wake_on_handoff,
         actor: actor,
         deps:
           Composition.deps(member.network, config,
             caller: Composition.caller(member, actor),
             acting: {member.actor.id, actor}
           )
       )}
    else
      {:error, :not_member} ->
        {:forbidden, "this key is not a member of network #{network}"}

      {:error, :key_without_network} ->
        {:forbidden, "this API key is not associated with a network; create a new one"}

      {:error, :key_other_network} ->
        {:forbidden, "this API key belongs to another network"}

      {:error, _invalid} ->
        {:forbidden, "the configuration of network #{network} is not valid"}

      _ ->
        {:unauthorized, TejenteWeb.ApiAuth.challenge(network)}
    end
  end

  defp only_usable_tools(session, actor) do
    hidden =
      if(Authorization.allowed?(actor, @p_read), do: [], else: @claim_reads) ++
        if(Authorization.allowed?(actor, TejenteWeb.Mcp.Work.read_permission()),
          do: [],
          else: ["work"]
        ) ++
        if(Authorization.allowed?(actor, TejenteWeb.Mcp.Skill.read_permission()),
          do: [],
          else: ["skill"]
        ) ++
        if(Authorization.allowed?(actor, TejenteWeb.Mcp.Entity.read_permission()),
          do: [],
          else: ["entity"]
        ) ++
        if(Authorization.allowed?(actor, TejenteWeb.Mcp.Pointer.read_permission()),
          do: [],
          else: ["pointer"]
        ) ++
        if(Authorization.allowed?(actor, TejenteWeb.Mcp.Access.read_permission()),
          do: [],
          else: ["access"]
        ) ++
        hidden_secret(actor) ++
        if Enum.any?(TejenteWeb.Mcp.Role.visible_with(), &Authorization.allowed?(actor, &1)),
          do: [],
          else: ["role"]

    if hidden == [],
      do: session,
      else: Session.allow_tools(session, Enum.map(Definitions.tools(), &to_string/1) -- hidden)
  end

  # `events/list` leaves out what the key could not follow. The library reads this allow list from the
  # session, as it does the one of the tools, but has no function to set it.
  defp only_followable_events(session, actor) do
    case Events.hidden_from(actor) do
      [] ->
        session

      hidden ->
        names = Enum.map(Phantom.Cache.list(nil, __MODULE__, :events), & &1.name)
        Map.put(session, :allowed_events, names -- hidden)
    end
  end

  # either permission of the tool shows it: one asks, the other lists
  defp hidden_secret(actor) do
    permissions = [
      TejenteWeb.Mcp.Secret.read_permission(),
      TejenteWeb.Mcp.Secret.write_permission()
    ]

    if Enum.any?(permissions, &Authorization.allowed?(actor, &1)), do: [], else: ["secret"]
  end

  # A key belongs to one network (ADR-034). A key created before that rule has no
  # network and is refused until its owner creates a new one.
  defp key_for_network(%Actor{kind: :agent, network: nil}, _network),
    do: {:error, :key_without_network}

  defp key_for_network(%Actor{kind: :agent, network: network}, network), do: :ok
  defp key_for_network(%Actor{kind: :agent}, _network), do: {:error, :key_other_network}
  defp key_for_network(%Actor{kind: :user}, _network), do: :ok
end
