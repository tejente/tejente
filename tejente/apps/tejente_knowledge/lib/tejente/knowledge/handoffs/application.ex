defmodule Tejente.Knowledge.Handoffs.Application do
  @moduledoc "Use cases of handoffs (ADR-046): send, inbox, reply, acknowledge and expire."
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
      # an anchor may be a document in custody, seen under its rules
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.Handoffs.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.AccessRequests.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
