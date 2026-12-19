defmodule Tejente.Knowledge.Ingest.Domain do
  @moduledoc """
  Pure domain of import jobs: read, segment, extract, verify, reconcile and propose.

  Depends only on `Shared` and `Tejente.Knowledge.Shared.Domain`: never on the domain of
  another module, Ecto or infrastructure.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
