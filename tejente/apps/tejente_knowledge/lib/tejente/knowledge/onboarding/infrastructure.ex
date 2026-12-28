defmodule Tejente.Knowledge.Onboarding.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Onboarding."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Onboarding.Domain
    ],
    exports: :all
end
