defmodule Tejente.Accounts.LegalTexts.Infrastructure do
  @moduledoc false
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Accounts.Shared.Infrastructure,
      Tejente.Accounts.LegalTexts.Domain,
      # the port of what a new account accepted, implemented here (LT12)
      Tejente.Accounts.Users.Domain
    ],
    exports: :all
end
