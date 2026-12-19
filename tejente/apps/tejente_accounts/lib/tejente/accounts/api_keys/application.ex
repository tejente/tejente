defmodule Tejente.Accounts.ApiKeys.Application do
  @moduledoc false
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Accounts.Shared.Domain,
      Tejente.Accounts.ApiKeys.Domain,
      # same context: the key's permissions are capped by the owner's roles
      Tejente.Accounts.Users.Domain,
      Tejente.Accounts.Users.Application,
      Tejente.AccountsContracts
    ],
    exports: :all
end
