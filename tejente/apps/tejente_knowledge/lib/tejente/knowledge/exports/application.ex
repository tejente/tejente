defmodule Tejente.Knowledge.Exports.Application do
  @moduledoc """
  Use cases of the export of a whole network (ADR-157). Asking, seeing, downloading and removing are for an
  administrator of the network by membership, signed in, asked for again on each call; preparing and sweeping
  are background processes.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.Exports.Domain,
      Logger
    ],
    exports: :all
end
