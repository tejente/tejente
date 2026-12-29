defmodule Tejente.Knowledge.ExternalSystems.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.ExternalSystems."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.ExternalSystems.Domain
    ],
    exports: :all
end
