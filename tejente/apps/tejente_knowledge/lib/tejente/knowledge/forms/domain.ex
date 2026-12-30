defmodule Tejente.Knowledge.Forms.Domain do
  @moduledoc "Pure domain of the forms of an area (FM, SPRINT-165): fields, versions, states and submissions."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
