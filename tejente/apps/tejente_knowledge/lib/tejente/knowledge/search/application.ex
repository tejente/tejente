defmodule Tejente.Knowledge.Search.Application do
  @moduledoc """
  Use cases of search, retrieve, explore and the review queue; usage log and question cache.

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
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Entities.Application,
      Tejente.Knowledge.Pointers.Application,
      Tejente.Knowledge.Graph.Domain,
      Tejente.Knowledge.Disputes.Domain,
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Subscriptions.Domain,
      Tejente.Knowledge.Ingest.Domain,
      Tejente.Knowledge.Search.Domain,
      Tejente.Knowledge.History.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
