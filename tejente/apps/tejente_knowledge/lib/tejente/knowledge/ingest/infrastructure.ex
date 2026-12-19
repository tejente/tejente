defmodule Tejente.Knowledge.Ingest.Infrastructure do
  @moduledoc "Adapters (Ecto and in-memory) of the ports of Tejente.Knowledge.Ingest."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Ingest.Domain,
      Tejente.Knowledge.Ingest.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
