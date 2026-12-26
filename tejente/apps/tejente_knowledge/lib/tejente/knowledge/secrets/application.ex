defmodule Tejente.Knowledge.Secrets.Application do
  @moduledoc """
  Use cases of one-time secrets. Sent ones (ADR-103): create, list and cancel for the sender; open, ask for a
  PIN and reveal for whoever holds the link. Requested ones (ADR-104): request, list and reveal for the
  requester; open, ask for a PIN and paste for whoever holds the paste link. And, for both, the list of a
  person, cancel, the audit and the sweep of the expired.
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
      Tejente.Knowledge.Secrets.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
