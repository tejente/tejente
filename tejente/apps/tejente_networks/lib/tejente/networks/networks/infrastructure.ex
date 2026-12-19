defmodule Tejente.Networks.Networks.Infrastructure do
  @moduledoc false
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Networks.Shared.Domain,
      Tejente.Networks.Shared.Infrastructure,
      Tejente.Networks.Networks.Domain,
      Tejente.Networks.Networks.Application
    ],
    exports: :all
end
