defmodule Tejente.Knowledge.Skills.Application do
  @moduledoc "Use cases of the skill library (ADR-058): publish, list, get, install, report, retire, archive, reactivate and the panel; approving is `decide`."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.Handoffs.Application,
      Tejente.Knowledge.Skills.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
