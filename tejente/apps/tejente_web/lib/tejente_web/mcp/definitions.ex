defmodule TejenteWeb.Mcp.Definitions do
  @moduledoc """
  The tools of the server and where each one is defined (ADR-096): one module per tool, with plain
  functions `schema/0` (its input), `description/0` (what `tools/list` says) and `help/0` (what `help`
  says). `Router` registers each tool with it, in the order `tools/list` follows.

  The schemas are closed objects (no actor, no state, no unknown field, MC2) with a mandatory
  `requestId` on writes.
  """
  alias __MODULE__.{
    Access,
    AdminLog,
    AgentKey,
    CatchUp,
    Custody,
    Decide,
    Dispute,
    Entity,
    ExpectQuestions,
    Explore,
    Form,
    GetClaim,
    Handoff,
    Help,
    History,
    Ingest,
    Link,
    Listen,
    ListAreas,
    ListClaims,
    ListImports,
    ListSubscriptions,
    ManageAreas,
    Member,
    MoveClaim,
    Neighbours,
    Onboarding,
    Paths,
    Pending,
    Pointer,
    Propose,
    ReportGap,
    Role,
    Search,
    Secret,
    Skill,
    Subscribe,
    Trace,
    UpdateGap,
    Whoami,
    WhoKnows,
    Work,
    Workflow
  }

  @modules %{
    # reading
    help: Help,
    whoami: Whoami,
    onboarding: Onboarding,
    list_areas: ListAreas,
    search: Search,
    who_knows: WhoKnows,
    get_claim: GetClaim,
    list_claims: ListClaims,
    explore: Explore,
    trace: Trace,
    neighbours: Neighbours,
    paths: Paths,
    history: History,
    catch_up: CatchUp,
    list_imports: ListImports,
    list_subscriptions: ListSubscriptions,
    # writing
    propose: Propose,
    ingest: Ingest,
    link: Link,
    dispute: Dispute,
    report_gap: ReportGap,
    subscribe: Subscribe,
    decide: Decide,
    update_gap: UpdateGap,
    expect_questions: ExpectQuestions,
    move_claim: MoveClaim,
    # coordination
    custody: Custody,
    secret: Secret,
    handoff: Handoff,
    work: Work,
    entity: Entity,
    pointer: Pointer,
    workflow: Workflow,
    form: Form,
    access: Access,
    skill: Skill,
    listen: Listen,
    pending: Pending,
    # network administration (ADR-035): the `networks` use cases behind the admin screens, so a key of
    # a network admin can configure the network from MCP. The membership `admin` flag decides on every
    # call.
    role: Role,
    manage_areas: ManageAreas,
    member: Member,
    admin_log: AdminLog,
    agent_key: AgentKey
  }

  @doc "The definition module of each tool."
  @spec modules() :: %{atom() => module()}
  def modules, do: @modules

  @doc "The names of every tool."
  @spec tools() :: [atom()]
  def tools, do: Map.keys(@modules)

  # The schema a tool validates its input with (ADR-049): the same map the Router advertises, so the
  # error a model reads and the contract it was given cannot drift apart.
  @doc "The input schema of `tool`."
  @spec input(atom()) :: map()
  def input(tool), do: Map.fetch!(@modules, tool).schema()

  @doc "The `help` entry of `tool`."
  @spec help(atom()) :: map()
  def help(tool), do: Map.fetch!(@modules, tool).help()

  @doc "The `help` entry of every tool."
  @spec entries() :: %{atom() => map()}
  def entries, do: Map.new(@modules, fn {tool, definition} -> {tool, definition.help()} end)
end
