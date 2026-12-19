defmodule Tejente.Knowledge.Subscriptions.Infrastructure do
  @moduledoc "Adapters (Ecto and in-memory) of the ports of Tejente.Knowledge.Subscriptions."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Subscriptions.Domain,
      Tejente.Knowledge.Subscriptions.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
