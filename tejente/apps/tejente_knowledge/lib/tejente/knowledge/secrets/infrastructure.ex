defmodule Tejente.Knowledge.Secrets.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Secrets."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Secrets.Domain
    ],
    exports: :all
end
