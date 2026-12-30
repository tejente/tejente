defmodule Tejente.Knowledge.Forms.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Forms."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Forms.Domain
    ],
    exports: :all
end
