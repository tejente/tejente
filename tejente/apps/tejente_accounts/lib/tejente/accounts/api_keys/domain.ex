defmodule Tejente.Accounts.ApiKeys.Domain do
  @moduledoc false
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Accounts.Shared.Domain, Tejente.AccountsContracts],
    exports: :all
end
