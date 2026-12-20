defmodule Tejente.Knowledge.Claims.Application do
  @moduledoc """
  Use cases of claims: proposal, publication, versions, review, renewal, archive and merge.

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
      Tejente.Knowledge.Skills.Domain,
      Tejente.Knowledge.Skills.Application,
      Tejente.Knowledge.Entities.Domain,
      Tejente.Knowledge.Entities.Application,
      Tejente.Knowledge.Pointers.Domain,
      Tejente.Knowledge.Pointers.Application,
      Tejente.Knowledge.AccessRequests.Application,
      Tejente.Knowledge.Workflows.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
