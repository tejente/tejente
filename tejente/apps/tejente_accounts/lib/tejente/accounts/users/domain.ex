defmodule Tejente.Accounts.Users.Domain do
  @moduledoc false
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Accounts.Shared.Domain, Tejente.AccountsContracts],
    exports: :all
end
