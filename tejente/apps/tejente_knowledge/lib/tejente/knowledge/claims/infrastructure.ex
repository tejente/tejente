defmodule Tejente.Knowledge.Claims.Infrastructure do
  @moduledoc "Adapters (Ecto and in-memory) of the ports of Tejente.Knowledge.Claims."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Claims.Domain,
      Tejente.Knowledge.Claims.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
