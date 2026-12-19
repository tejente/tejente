defmodule Tejente.Knowledge.Subscriptions.Domain do
  @moduledoc """
  Pure domain of subscriptions to claims, areas and queries, and notice routing.

  Depends only on `Shared` and `Tejente.Knowledge.Shared.Domain`: never on the domain of
  another module, Ecto or infrastructure.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
