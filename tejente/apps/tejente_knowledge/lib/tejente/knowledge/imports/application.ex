defmodule Tejente.Knowledge.Imports.Application do
  @moduledoc """
  The part of `knowledge` in the import of a whole network (ADR-158): checking a package, writing its rows and
  contents, purging what a failed import left and rebuilding the indexes. The composition root orchestrates it
  after `networks` authorised the instance administrator; none of it is reached by a member.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Exports.Domain,
      Tejente.Knowledge.Imports.Domain,
      Logger
    ],
    exports: :all
end
