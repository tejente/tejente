defmodule Tejente.Knowledge.Documents.Domain do
  @moduledoc "Pure domain of documents in custody (ADR-043): who sees one and how it changes."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
