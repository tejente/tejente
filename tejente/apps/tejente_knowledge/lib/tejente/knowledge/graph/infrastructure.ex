defmodule Tejente.Knowledge.Graph.Infrastructure do
  @moduledoc "Adapters (Ecto and in-memory) of the ports of Tejente.Knowledge.Graph."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Graph.Domain,
      Tejente.Knowledge.Graph.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
