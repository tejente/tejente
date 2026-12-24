defmodule Tejente.Networks.Networks.Application do
  @moduledoc """
  Network lifecycle use cases (ADR-031): create, suspend, resume, export and
  delete. Instance admin only; the admin has no membership, so it never reads
  claims (ADR-032). With registration open, whoever registers creates one of their own (OR3).
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Networks.Shared.Domain,
      Tejente.Networks.AdminLog.Domain,
      Tejente.Networks.Networks.Domain,
      Tejente.Networks.Memberships.Domain,
      Tejente.Networks.Settings.Domain,
      Tejente.Networks.Roles.Domain,
      Tejente.NetworksContracts
    ],
    exports: :all
end
