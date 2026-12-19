defmodule Tejente.Knowledge.Skills.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Skills."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Skills.Domain,
      Tejente.Knowledge.Skills.Application
    ],
    exports: :all
end
