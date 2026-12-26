defmodule Tejente.Accounts.Users.Infrastructure do
  @moduledoc false
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.EventBus,
      Tejente.Accounts.Shared.Domain,
      Tejente.Accounts.Shared.Infrastructure,
      Tejente.Accounts.Users.Domain,
      Tejente.Accounts.Users.Application,
      Tejente.NetworksContracts
    ],
    exports: :all
end
