defmodule Tejente.Knowledge.Entities.Domain do
  @moduledoc "Pure domain of entities (ADR-060): the light things knowledge hangs on, typed by the owner of an area."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
