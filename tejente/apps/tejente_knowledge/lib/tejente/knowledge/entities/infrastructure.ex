defmodule Tejente.Knowledge.Entities.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Entities."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Entities.Domain,
      Tejente.Knowledge.Entities.Application,
      Tejente.Knowledge.Work.Domain
    ],
    exports: :all
end
