defmodule Tejente.Networks.AdminLog.Infrastructure do
  @moduledoc false
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.AccountsContracts,
      Tejente.KnowledgeContracts,
      Tejente.Networks.Shared.Infrastructure,
      Tejente.Networks.AdminLog.Domain
    ],
    exports: :all
end
