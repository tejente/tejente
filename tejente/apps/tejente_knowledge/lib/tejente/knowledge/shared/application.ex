defmodule Tejente.Knowledge.Shared.Application do
  @moduledoc """
  Application pieces shared by the modules of the Knowledge context: `Context`,
  publication, suspicion cascades, notice routing and `AskLlm`. It may use the
  domain of every module, because a cascade crosses claims, graph, disputes and
  gaps in one transaction (ADR-030).
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Claims.Domain,
      Tejente.Knowledge.Graph.Domain,
      Tejente.Knowledge.Disputes.Domain,
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Subscriptions.Domain,
      Tejente.Knowledge.Ingest.Domain,
      Tejente.Knowledge.Search.Domain,
      Tejente.Knowledge.History.Domain,
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Handoffs.Domain,
      Tejente.Knowledge.Pointers.Domain,
      Tejente.Knowledge.AccessRequests.Domain,
      Tejente.Knowledge.Workflows.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Cases.Domain,
      Tejente.Knowledge.Follows.Domain,
      Tejente.Knowledge.ExternalSystems.Domain,
      Tejente.KnowledgeContracts,
      # CU36: the line about a stored content that cannot be read (`VaultRead`)
      Logger
    ],
    exports: :all
end
