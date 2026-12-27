defmodule Tejente.Knowledge.Shared.Domain do
  @moduledoc "Domain concepts shared by the modules of the Knowledge context."
  use Boundary,
    top_level?: true,
    type: :strict,
    # Decimal: what an AI credit spent and its limits are amounts of money (AIK9)
    deps: [Tejente.Shared, Decimal],
    exports: :all
end
