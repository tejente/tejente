defmodule Tejente.Knowledge.AccessRequests.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.AccessRequests."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.AccessRequests.Domain
    ],
    exports: :all
end
