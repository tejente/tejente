defmodule Tejente.Knowledge.Shared.Application.Permissions do
  @moduledoc """
  Capabilities of the knowledge context (ADR-034), checked at the delivery edge
  (`TejenteWeb.Net` and the MCP `ToolKit`) because the use cases keep the
  domain rules (visibility, ownership and delegations) and take the domain actor,
  not a `Tejente.Shared.Actor`.

  They are implicit for every authenticated user
  (`config :tejente_accounts, Tejente.Accounts.Authorization, implicit_permissions:`) and an API
  key carries a subset. The capability is a ceiling, never a replacement for the
  domain rules: `knowledge.claim.decide` says that the caller may try to decide;
  the area's owner still decides where.
  """
  use Tejente.Shared.Permissions,
      ~w(
      knowledge.access.read
      knowledge.access.write
      knowledge.ai_cost.manage
      knowledge.ai_cost.read
      knowledge.ai_cost.read_network
      knowledge.area.read
      knowledge.claim.audit
      knowledge.claim.decide
      knowledge.claim.dispute
      knowledge.claim.explore
      knowledge.claim.ingest
      knowledge.claim.propose
      knowledge.claim.read
      knowledge.claim.subscribe
      knowledge.document.read
      knowledge.document.write
      knowledge.entity.read
      knowledge.entity.trust
      knowledge.entity.write
      knowledge.gap.report
      knowledge.handoff.read
      knowledge.handoff.write
      knowledge.graph.link
      knowledge.pending.read
      knowledge.pointer.read
      knowledge.pointer.write
      knowledge.secret.read
      knowledge.secret.write
      knowledge.skill.govern
      knowledge.skill.read
      knowledge.skill.write
      knowledge.work.read
      knowledge.work.write
      knowledge.workflow.read
      knowledge.workflow.write
    )
end
