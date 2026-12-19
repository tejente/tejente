defmodule Tejente.Networks.Settings.Infrastructure do
  @moduledoc false
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Networks.Shared.Domain,
      Tejente.Networks.Shared.Infrastructure,
      Tejente.Networks.Settings.Domain,
      Tejente.Networks.Settings.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
