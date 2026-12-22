defmodule Tejente.Knowledge.Secrets.Domain do
  @moduledoc "Pure domain of one-time secrets (ADR-103): text encrypted in the browser, read once."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain],
    exports: :all
end
