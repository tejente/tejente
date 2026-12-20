defmodule Tejente.Knowledge.Workflows.Domain do
  @moduledoc "Pure domain of workflow templates (ADR-080): the matrix of phases of an area and its versions."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
