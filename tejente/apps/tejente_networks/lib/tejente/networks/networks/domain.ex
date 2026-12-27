defmodule Tejente.Networks.Networks.Domain do
  @moduledoc "Pure domain of networks: the tenant aggregate and its identity (ADR-031)."
  use Boundary,
    top_level?: true,
    type: :strict,
    # Decimal: the monthly cap of the AI credits is an amount of money (AIK8)
    deps: [Tejente.Shared, Tejente.Networks.Shared.Domain, Tejente.NetworksContracts, Decimal],
    exports: :all
end
