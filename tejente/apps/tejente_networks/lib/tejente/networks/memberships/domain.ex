defmodule Tejente.Networks.Memberships.Domain do
  @moduledoc "Who acts in a network and as which domain actor (ADR-032)."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Networks.Shared.Domain],
    exports: :all
end
