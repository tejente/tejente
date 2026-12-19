defmodule Tejente.Knowledge.Handoffs.Domain do
  @moduledoc "Pure domain of handoffs (ADR-046): work passed to somebody, anchored and short-lived."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
