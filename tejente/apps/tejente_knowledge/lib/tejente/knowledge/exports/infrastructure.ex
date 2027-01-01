defmodule Tejente.Knowledge.Exports.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Exports."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.ExternalSystems.Infrastructure,
      Tejente.Knowledge.Exports.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
