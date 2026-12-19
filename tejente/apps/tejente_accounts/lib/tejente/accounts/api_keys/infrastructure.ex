defmodule Tejente.Accounts.ApiKeys.Infrastructure do
  @moduledoc false
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Accounts.Shared.Domain,
      Tejente.Accounts.Shared.Infrastructure,
      Tejente.Accounts.ApiKeys.Domain,
      Tejente.Accounts.ApiKeys.Application
    ],
    exports: :all
end
