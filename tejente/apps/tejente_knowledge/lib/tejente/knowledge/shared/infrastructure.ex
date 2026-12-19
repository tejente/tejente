defmodule Tejente.Knowledge.Shared.Infrastructure do
  @moduledoc "Repo, outbox and transaction adapter of the Knowledge context."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.EventBus,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.NetworksContracts
    ],
    exports: :all
end
