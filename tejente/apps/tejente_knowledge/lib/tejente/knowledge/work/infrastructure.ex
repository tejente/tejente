defmodule Tejente.Knowledge.Work.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Work."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Work.Application
    ],
    exports: :all
end
