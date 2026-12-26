defmodule Tejente.Knowledge.Follows.Infrastructure do
  @moduledoc "Adapters of the workflow subscriptions."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Follows.Domain,
      Logger
    ],
    exports: :all
end
