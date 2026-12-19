defmodule Tejente.Networks.AdminLog.Application do
  @moduledoc "Reading the admin log (SPRINT-042)."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Networks.Shared.Domain,
      Tejente.Networks.AdminLog.Domain,
      Tejente.Networks.Memberships.Domain,
      Tejente.Networks.Memberships.Application,
      Tejente.Networks.Networks.Domain,
      Tejente.Networks.Networks.Application
    ],
    exports: :all
end
