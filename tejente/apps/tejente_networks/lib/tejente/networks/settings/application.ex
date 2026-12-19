defmodule Tejente.Networks.Settings.Application do
  @moduledoc "Use cases that change the settings of a network: its areas (AR2)."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.NetworksContracts,
      Tejente.KnowledgeContracts,
      Tejente.Networks.Shared.Domain,
      Tejente.Networks.AdminLog.Domain,
      Tejente.Networks.Settings.Domain,
      Tejente.Networks.Memberships.Domain,
      Tejente.Networks.Memberships.Application,
      Tejente.Networks.Networks.Domain,
      Tejente.Networks.Roles.Domain,
      Tejente.Networks.Networks.Application
    ],
    exports: :all
end
