defmodule Tejente.Knowledge.Skills.Domain do
  @moduledoc "Pure domain of the skill library (ADR-058): skills of an area and the versions its owner approves."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
