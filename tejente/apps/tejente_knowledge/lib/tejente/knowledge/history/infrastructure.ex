defmodule Tejente.Knowledge.History.Infrastructure do
  @moduledoc "Adapters (Ecto and in-memory) of the ports of Tejente.Knowledge.History."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.History.Domain,
      Tejente.Knowledge.History.Application,
      Tejente.KnowledgeContracts,
      Tejente.NetworksContracts
    ],
    exports: :all
end
