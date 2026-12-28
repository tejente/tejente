defmodule Tejente.Knowledge.Onboarding.Domain do
  @moduledoc "Pure domain of the onboarding guide (ADR-130): what is offered to whom and the port of the choices."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain],
    exports: :all
end
