defmodule Tejente.Knowledge.Pointers.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Pointers."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Pointers.Domain,
      Tejente.Knowledge.Pointers.Application
    ],
    exports: :all
end
