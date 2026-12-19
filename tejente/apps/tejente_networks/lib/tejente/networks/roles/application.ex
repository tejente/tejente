defmodule Tejente.Networks.Roles.Application do
  @moduledoc "Use cases of the role catalog of a network (RO1-RO3, RO8)."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.NetworksContracts,
      Tejente.Networks.Shared.Domain,
      Tejente.Networks.Roles.Domain,
      Tejente.Networks.Memberships.Domain,
      Tejente.Networks.Memberships.Application,
      Tejente.Networks.Settings.Domain,
      Tejente.Networks.Networks.Domain,
      Tejente.Networks.Networks.Application
    ],
    exports: :all
end
