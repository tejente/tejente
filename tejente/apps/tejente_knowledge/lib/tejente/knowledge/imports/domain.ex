defmodule Tejente.Knowledge.Imports.Domain do
  @moduledoc "Ports and pure rules of the import of a whole network into `knowledge` (ADR-158)."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain],
    exports: :all
end
