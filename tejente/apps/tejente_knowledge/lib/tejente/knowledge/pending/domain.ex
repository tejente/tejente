defmodule Tejente.Knowledge.Pending.Domain do
  @moduledoc "Pure domain of `pending` (ADR-072): what waits for somebody, in what order and how much."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
