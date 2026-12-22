defmodule Tejente.Knowledge.Secrets.Domain do
  @moduledoc "Pure domain of one-time secrets (ADR-103, ADR-104): text sent or asked for, read once."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain],
    exports: :all
end
