defmodule Tejente.Knowledge.Pointers.Domain do
  @moduledoc "Pure domain of pointers (ADR-061): an arrow to an entity and the versioned instructions the owner of the area approves."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
