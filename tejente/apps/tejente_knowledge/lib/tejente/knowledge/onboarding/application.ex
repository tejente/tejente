defmodule Tejente.Knowledge.Onboarding.Application do
  @moduledoc "Use cases of the onboarding guide (ADR-130): read it, decline it and what `whoami` offers."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Onboarding.Domain
    ],
    exports: :all
end
