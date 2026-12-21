defmodule TejenteWeb.Mcp.Definitions do
  @moduledoc """
  Where a tool is defined (ADR-096): one module per tool, with plain functions `schema/0` (its input),
  `description/0` (what `tools/list` says) and `help/0` (what `help` says). `Schemas` and
  `Help.Catalog` read the tools of this list from their module; `Router` registers them with it. The
  tools not listed here are still written in those files.
  """
  alias __MODULE__.{
    Dispute,
    Explore,
    GetClaim,
    Help,
    History,
    Ingest,
    Link,
    ListAreas,
    ListClaims,
    ListImports,
    ListSubscriptions,
    Neighbours,
    Paths,
    Propose,
    ReportGap,
    Search,
    Subscribe,
    Trace,
    Whoami
  }

  @modules %{
    trace: Trace,
    whoami: Whoami,
    help: Help,
    list_areas: ListAreas,
    search: Search,
    get_claim: GetClaim,
    list_claims: ListClaims,
    explore: Explore,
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
    subscribe: Subscribe
  }

  @doc "The definition module of each tool that has one."
  @spec modules() :: %{atom() => module()}
  def modules, do: @modules
end
