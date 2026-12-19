defmodule Tejente.Networks.Roles.Infrastructure do
  @moduledoc false
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Networks.Shared.Domain,
      Tejente.Networks.Shared.Infrastructure,
      Tejente.Networks.Roles.Domain,
      Tejente.Networks.Roles.Application
    ],
    exports: :all
end
