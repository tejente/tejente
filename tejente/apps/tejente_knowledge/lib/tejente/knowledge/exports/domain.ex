defmodule Tejente.Knowledge.Exports.Domain do
  @moduledoc """
  Pure domain of the export of a whole network (ADR-157): the export and its states, what of its rows refers
  to the vault, and the ports.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain],
    exports: :all
end
