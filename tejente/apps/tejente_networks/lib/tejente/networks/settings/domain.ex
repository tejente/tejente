defmodule Tejente.Networks.Settings.Domain do
  @moduledoc "Per-network configuration (ADR-031): areas and policies, LLM, vault, quotas."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Networks.Shared.Domain],
    exports: :all
end
