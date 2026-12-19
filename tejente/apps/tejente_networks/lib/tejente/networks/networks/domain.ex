defmodule Tejente.Networks.Networks.Domain do
  @moduledoc "Pure domain of networks: the tenant aggregate and its identity (ADR-031)."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Networks.Shared.Domain, Tejente.NetworksContracts],
    exports: :all
end
