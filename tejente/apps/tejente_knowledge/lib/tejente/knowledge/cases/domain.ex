defmodule Tejente.Knowledge.Cases.Domain do
  @moduledoc "Pure domain of cases (ADR-081): a run of a workflow and which phase follows."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Workflows.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
