defmodule Tejente.Accounts.Users.Application do
  @moduledoc false
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Accounts.Shared.Domain,
      Tejente.Accounts.Users.Domain,
      Tejente.AccountsContracts
    ],
    exports: :all
end
