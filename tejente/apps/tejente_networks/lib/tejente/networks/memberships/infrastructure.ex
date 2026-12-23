defmodule Tejente.Networks.Memberships.Infrastructure do
  @moduledoc false
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.EventBus,
      Tejente.Networks.Shared.Domain,
      Tejente.Networks.Shared.Infrastructure,
      Tejente.Networks.Memberships.Domain,
      Tejente.Networks.Memberships.Application
    ],
    exports: :all
end
