defmodule Tejente.Knowledge.History.Application do
  @moduledoc """
  Use cases of trace, history and the temporal projection of claims.

  May use the domain of every Knowledge module (one transaction can cross them)
  and the shared application pieces; adapters are injected, never referenced.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Claims.Domain,
      Tejente.Knowledge.Graph.Domain,
      Tejente.Knowledge.Disputes.Domain,
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Subscriptions.Domain,
      Tejente.Knowledge.Ingest.Domain,
      Tejente.Knowledge.Search.Domain,
      Tejente.Knowledge.History.Domain,
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.Handoffs.Domain,
      Tejente.Knowledge.Cases.Domain,
      Tejente.Knowledge.Workflows.Domain,
      Tejente.Knowledge.Workflows.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
