defmodule Tejente.Knowledge.Cases.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Cases."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Cases.Domain
    ],
    exports: :all
end
