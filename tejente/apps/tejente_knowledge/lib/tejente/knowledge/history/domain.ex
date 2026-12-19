defmodule Tejente.Knowledge.History.Domain do
  @moduledoc """
  Pure domain of trace, history and the temporal projection of claims.

  Depends only on `Shared` and `Tejente.Knowledge.Shared.Domain`: never on the domain of
  another module, Ecto or infrastructure.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
