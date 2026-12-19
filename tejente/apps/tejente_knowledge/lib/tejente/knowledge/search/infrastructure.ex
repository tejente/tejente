defmodule Tejente.Knowledge.Search.Infrastructure do
  @moduledoc "Adapters (Ecto and in-memory) of the ports of Tejente.Knowledge.Search."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Search.Domain,
      Tejente.Knowledge.Search.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
