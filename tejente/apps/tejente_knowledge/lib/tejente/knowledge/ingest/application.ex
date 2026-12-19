defmodule Tejente.Knowledge.Ingest.Application do
  @moduledoc """
  Use cases of import jobs: read, segment, extract, verify, reconcile and propose.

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
      # ingest proposes what it extracts
      Tejente.Knowledge.Claims.Application,
      Tejente.Knowledge.Claims.Domain,
      # ingest can read a document in custody, under its rules (ADR-043)
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.Documents.Domain,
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
