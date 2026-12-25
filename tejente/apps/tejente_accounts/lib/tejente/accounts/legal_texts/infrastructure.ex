defmodule Tejente.Accounts.LegalTexts.Infrastructure do
  @moduledoc false
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Accounts.Shared.Infrastructure,
      Tejente.Accounts.LegalTexts.Domain
    ],
    exports: :all
end
