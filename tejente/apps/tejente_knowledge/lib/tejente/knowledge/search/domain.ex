defmodule Tejente.Knowledge.Search.Domain do
  @moduledoc """
  Pure domain of search, retrieve, explore and the review queue; usage log and question cache.

  Depends only on `Shared` and `Tejente.Knowledge.Shared.Domain`: never on the domain of
  another module, Ecto or infrastructure.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
