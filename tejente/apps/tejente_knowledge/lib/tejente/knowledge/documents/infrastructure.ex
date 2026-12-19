defmodule Tejente.Knowledge.Documents.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Documents."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Documents.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
