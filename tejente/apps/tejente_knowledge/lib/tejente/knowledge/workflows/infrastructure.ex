defmodule Tejente.Knowledge.Workflows.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Workflows."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Workflows.Domain
    ],
    exports: :all
end
