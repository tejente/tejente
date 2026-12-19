defmodule Tejente.Knowledge.Handoffs.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Handoffs."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Handoffs.Domain,
      Tejente.Knowledge.Handoffs.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
