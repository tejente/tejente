defmodule Tejente.Accounts.LegalTexts.Application do
  @moduledoc false
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Accounts.LegalTexts.Domain],
    exports: :all
end
