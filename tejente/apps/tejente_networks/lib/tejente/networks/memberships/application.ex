defmodule Tejente.Networks.Memberships.Application do
  @moduledoc "Membership use cases (ADR-032)."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.NetworksContracts,
      Tejente.Networks.Shared.Domain,
      Tejente.Networks.AdminLog.Domain,
      Tejente.Networks.Memberships.Domain,
      Tejente.Networks.Settings.Domain,
      Tejente.Networks.Networks.Domain,
      Tejente.Networks.Roles.Domain,
      Tejente.Networks.Networks.Application
    ],
    exports: :all
end
