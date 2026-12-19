defmodule Tejente.Knowledge.AccessRequests.Application do
  @moduledoc "Use cases of access requests (ADR-069): request, list, get, cancel, revoke and the expiry process; approving or rejecting is `decide`."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.AccessRequests.Domain,
      # who asked is told by handoff
      Tejente.Knowledge.Handoffs.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
