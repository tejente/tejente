defmodule Tejente.Knowledge.Pending.Infrastructure do
  @moduledoc "Persistence of the trays of `pending` (ADR-073)."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Pending.Domain
    ],
    exports: :all
end
