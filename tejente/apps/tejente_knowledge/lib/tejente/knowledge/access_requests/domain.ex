defmodule Tejente.Knowledge.AccessRequests.Domain do
  @moduledoc "Pure domain of access requests (ADR-069): the request for a door area and the grant its approval gives."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
