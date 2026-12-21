defmodule TejenteWeb.Mcp.Definitions do
  @moduledoc """
  Where a tool is defined (ADR-096): one module per tool, with plain functions `schema/0` (its input),
  `description/0` (what `tools/list` says) and `help/0` (what `help` says). `Schemas` and
  `Help.Catalog` read the tools of this list from their module; `Router` registers them with it. The
  tools not listed here are still written in those files.
  """
  alias __MODULE__.{
    Access,
    AdminLog,
    AgentKey,
    Custody,
    Decide,
    Dispute,
    Entity,
    ExpectQuestions,
    Explore,
    GetClaim,
    Handoff,
    Help,
    History,
    Ingest,
    Link,
    ListAreas,
    ListClaims,
    ListImports,
    ListSubscriptions,
    Listen,
    ManageAreas,
    Member,
    MoveClaim,
    Neighbours,
    Paths,
    Pending,
    Pointer,
    Propose,
    ReportGap,
    Role,
    Search,
    Skill,
    Subscribe,
    Trace,
    UpdateGap,
    Whoami,
    Work,
    Workflow
  }

  @modules %{
    help: Help,
    whoami: Whoami,
    list_areas: ListAreas,
    search: Search,
    get_claim: GetClaim,
    list_claims: ListClaims,
    explore: Explore,
    trace: Trace,
    neighbours: Neighbours,
    paths: Paths,
    history: History,
    list_imports: ListImports,
    list_subscriptions: ListSubscriptions,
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
    listen: Listen,
    pending: Pending,
    custody: Custody,
    handoff: Handoff,
    work: Work,
    entity: Entity,
    access: Access,
    pointer: Pointer,
    skill: Skill,
    workflow: Workflow,
    role: Role,
    manage_areas: ManageAreas,
    member: Member,
    admin_log: AdminLog,
    agent_key: AgentKey
  }

  @doc "The definition module of each tool that has one."
  @spec modules() :: %{atom() => module()}
  def modules, do: @modules
end
