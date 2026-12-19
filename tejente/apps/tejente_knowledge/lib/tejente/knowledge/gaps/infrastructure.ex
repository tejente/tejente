defmodule Tejente.Knowledge.Gaps.Infrastructure do
  @moduledoc "Adapters (Ecto and in-memory) of the ports of Tejente.Knowledge.Gaps."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Gaps.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
