defmodule Tejente.Knowledge.Disputes.Infrastructure do
  @moduledoc "Adapters (Ecto and in-memory) of the ports of Tejente.Knowledge.Disputes."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Disputes.Domain,
      Tejente.Knowledge.Disputes.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
